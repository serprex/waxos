// Timers. The host has them, by number, & sends their signals, so they work whatever the program is doing
#include "wax.h"
#include "event.h"
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

extern union sigval __sigval[]; // in signal.c
// the clock each goes by
static unsigned char clk[TIMERS];
#define CPU(i) (clk[i] == CLOCK_PROCESS_CPUTIME_ID)

// One for SIGEV_THREAD. A thread of its own waits for the time, & starts another for each. L_SIGNALS is for these too
typedef struct {
	_Atomic int turn; // changes with the rest, which wakes the thread
	int id, over;     // over: timer_delete was called
	long long at, every;
	struct sigevent e;
	pthread_attr_t attr;
} Ring;
static Ring *rings[TIMERS];
WAX(cores)(void);

int __quiet_thread(const pthread_attr_t *a, void *(*f)(void *), void *x) {
	pthread_attr_t own = { .__size = 65536, .__detached = PTHREAD_CREATE_DETACHED };
	pthread_t t;
	sigset_t all = -1ull, old;
	pthread_sigmask(SIG_SETMASK, &all, &old);
	int e = pthread_create(&t, a ? a : &own, f, x);
	pthread_sigmask(SIG_SETMASK, &old, NULL);
	return e;
}
static void *call(void *x) {
	struct sigevent e = *(struct sigevent *)x;
	free(x);
	e.sigev_notify_function(e.sigev_value);
	return NULL;
}
void __call_event(const struct sigevent *e, const pthread_attr_t *a) {
	struct sigevent *own = malloc(sizeof *own);
	if (!own) return;
	*own = *e;
	if (__quiet_thread(a, call, own)) free(own);
}
// at is by the program's CPU time, or by CLOCK_MONOTONIC
static long long timenow(int i) { return __now(CPU(i) ? CLOCK_PROCESS_CPUTIME_ID : CLOCK_MONOTONIC); }
static void *ring(void *x) {
	Ring *r = x;
	LOCK(L_SIGNALS);
	while (!r->over) {
		int cpu = CPU(r->id), turn = r->turn;
		long long now = timenow(r->id), n = 0;
		if (!r->at || now < r->at) {
			long long at = r->at;
			if (at && cpu) {
				// it can't come sooner than if all cores were ours. While the program does little this looks 100 times a second
				at = (at - now) / __wax_cores();
				at = __now(CLOCK_MONOTONIC) + (at < 10000000 ? 10000000 : at);
			}
			UNLOCK(L_SIGNALS);
			__wax_thread_wait32(&r->turn, turn, at);
			LOCK(L_SIGNALS);
			continue;
		}
		if (r->every) n = (now - r->at) / r->every;
		r->at = r->every ? r->at + (n + 1) * r->every : 0;
		__over[r->id] = n > INT_MAX ? INT_MAX : n;
		UNLOCK(L_SIGNALS);
		__call_event(&r->e, r->e.sigev_notify_attributes ? &r->attr : NULL);
		LOCK(L_SIGNALS);
	}
	UNLOCK(L_SIGNALS);
	free(r);
	__threads++;
	return NULL;
}
static int ring_new(int i, const struct sigevent *e) {
	Ring *r = malloc(sizeof *r);
	if (!r) return EAGAIN;
	*r = (Ring){ .id = i, .e = *e };
	if (e->sigev_notify_attributes) r->attr = *e->sigev_notify_attributes;
	int err = __quiet_thread(NULL, ring, r);
	if (err) free(r);
	else {
		rings[i] = r;
		// it isn't counted: once all others ended, so does the program
		__threads--;
	}
	return err;
}
static struct itimerspec spec(long long at, long long every) {
	return (struct itimerspec){ { every / 1000000000, every % 1000000000 }, { at / 1000000000, at % 1000000000 } };
}
// As the host's timer: at is 0 to stop it, & less to only ask
static int ring_set(Ring *r, long long at, long long every, struct itimerspec *old) {
	LOCK(L_SIGNALS);
	long long left = r->at ? r->at - timenow(r->id) : 0;
	if (r->at && left <= 0) left = 1;
	if (old) *old = spec(left, r->every);
	if (at >= 0) {
		r->at = at;
		r->every = every;
		r->turn++;
		WAKE(&r->turn, 1);
	}
	UNLOCK(L_SIGNALS);
	return 0;
}
static void ring_end(Ring *r) {
	LOCK(L_SIGNALS);
	r->over = 1;
	r->turn++;
	WAKE(&r->turn, 1);
	UNLOCK(L_SIGNALS);
}

unsigned alarm(unsigned n) {
	long long was[2] = {0};
	__wax_timer(0, SIGALRM, n ? __now(CLOCK_MONOTONIC) + n * 1000000000ll : 0, 0, was);
	return (was[0] + 999999999) / 1000000000;
}

int timer_create(clockid_t c, struct sigevent *restrict e, timer_t *restrict t) {
	int s = !e ? SIGALRM : e->sigev_notify != SIGEV_SIGNAL ? 0 : e->sigev_signo, i = 1, err = 0;
	if (c == CLOCK_THREAD_CPUTIME_ID) { errno = ENOTSUP; return -1; }
	if ((c != CLOCK_REALTIME && c != CLOCK_MONOTONIC && c != CLOCK_PROCESS_CPUTIME_ID) || (e && (e->sigev_notify < SIGEV_SIGNAL || e->sigev_notify > SIGEV_THREAD || (e->sigev_notify == SIGEV_SIGNAL && (s <= 0 || s >= NSIG_MAX))))) { errno = EINVAL; return -1; }
	LOCK(L_SIGNALS);
	while (i < TIMERS && __timer[i]) i++;
	if (i < TIMERS) __timer[i] = s + 1;
	UNLOCK(L_SIGNALS);
	if (i == TIMERS) { errno = EAGAIN; return -1; }
	rings[i] = NULL;
	clk[i] = c;
	if (e && e->sigev_notify == SIGEV_THREAD && (err = ring_new(i, e))) { __timer[i] = 0; return __ret(err); }
	__over[i] = 0;
	if (e) __sigval[i] = e->sigev_value;
	else __sigval[i].sival_int = i;
	*t = i;
	return 0;
}
static int bad(timer_t t) {
	if (t > 0 && t < TIMERS && __timer[t]) return 0;
	errno = EINVAL;
	return 1;
}
static int ns(const struct timespec *t, long long *n) {
	if (t->tv_sec < 0 || t->tv_nsec < 0 || t->tv_nsec > 999999999) return -1;
	*n = t->tv_sec > 4000000000 ? 4000000000000000000 : t->tv_sec * 1000000000 + t->tv_nsec;
	return 0;
}
// 64 more tells the host it's by CPU time
#define HOST(t) (CPU(t) ? (t) + 64 : (t))
// A signal that no handler here saw may have come since
static int over(timer_t t) {
	long long n[2];
	if (!rings[t] && !__wax_timer(HOST(t), __timer[t] - 1, -2, 0, n) && n[0] >= 0) __over[t] = n[0] > INT_MAX ? INT_MAX : n[0];
	return __over[t];
}
static int set(timer_t t, long long at, long long every, struct itimerspec *old) {
	if (rings[t]) return ring_set(rings[t], at, every, old);
	long long was[2];
	if (!at) over(t);
	if (__ret(__wax_timer(HOST(t), __timer[t] - 1, at, every, was))) return -1;
	if (old) *old = spec(was[0], was[1]);
	return 0;
}
int timer_settime(timer_t t, int fl, const struct itimerspec *restrict n, struct itimerspec *restrict old) {
	long long at, every;
	if (bad(t)) return -1;
	if (ns(&n->it_value, &at) || ns(&n->it_interval, &every)) { errno = EINVAL; return -1; }
	if (at) {
		if (!(fl & TIMER_ABSTIME)) at += timenow(t);
		else if (clk[t] == CLOCK_REALTIME) at += __now(CLOCK_MONOTONIC) - __now(CLOCK_REALTIME);
		// a time that's past is up at once
		if (at <= 0) at = 1;
	}
	return set(t, at, every, old);
}
int timer_gettime(timer_t t, struct itimerspec *now) { return bad(t) ? -1 : set(t, -1, 0, now); }
int timer_getoverrun(timer_t t) { return bad(t) ? -1 : over(t); }
int timer_delete(timer_t t) {
	if (bad(t) || set(t, 0, 0, NULL)) return -1;
	if (rings[t]) ring_end(rings[t]);
	__timer[t] = 0;
	return 0;
}
