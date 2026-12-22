// Timers. The host has them, by number, & sends their signals, so they work whatever the program is doing
#include "wax.h"
#include <limits.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>

extern union sigval __sigval[]; // in signal.c
// For each: its signal & 1, 0 when there's none, & whether it goes by CLOCK_REALTIME
static unsigned char used[TIMERS], real[TIMERS];

unsigned alarm(unsigned n) {
	long long was[2] = {0};
	__wax_timer(0, SIGALRM, n ? __now(CLOCK_MONOTONIC) + n * 1000000000ll : 0, 0, was);
	return (was[0] + 999999999) / 1000000000;
}

int timer_create(clockid_t c, struct sigevent *restrict e, timer_t *restrict t) {
	int s = !e ? SIGALRM : e->sigev_notify == SIGEV_NONE ? 0 : e->sigev_signo, i = 1;
	if (c == CLOCK_PROCESS_CPUTIME_ID || c == CLOCK_THREAD_CPUTIME_ID) { errno = ENOTSUP; return -1; }
	// there are no threads for SIGEV_THREAD
	if ((c != CLOCK_REALTIME && c != CLOCK_MONOTONIC) || (e && e->sigev_notify != SIGEV_NONE && (e->sigev_notify != SIGEV_SIGNAL || s <= 0 || s >= NSIG_MAX))) { errno = EINVAL; return -1; }
	while (i < TIMERS && used[i]) i++;
	if (i == TIMERS) { errno = EAGAIN; return -1; }
	used[i] = s + 1;
	real[i] = c == CLOCK_REALTIME;
	__over[i] = 0;
	if (e) __sigval[i] = e->sigev_value;
	else __sigval[i].sival_int = i;
	*t = i;
	return 0;
}
static int bad(timer_t t) {
	if (t > 0 && t < TIMERS && used[t]) return 0;
	errno = EINVAL;
	return 1;
}
static int ns(const struct timespec *t, long long *n) {
	if (t->tv_sec < 0 || t->tv_nsec < 0 || t->tv_nsec > 999999999) return -1;
	*n = t->tv_sec > 4000000000 ? 4000000000000000000 : t->tv_sec * 1000000000 + t->tv_nsec;
	return 0;
}
static int set(timer_t t, long long at, long long every, struct itimerspec *old) {
	long long was[2];
	if (__ret(__wax_timer(t, used[t] - 1, at, every, was))) return -1;
	if (old) *old = (struct itimerspec){ { was[1] / 1000000000, was[1] % 1000000000 }, { was[0] / 1000000000, was[0] % 1000000000 } };
	return 0;
}
int timer_settime(timer_t t, int fl, const struct itimerspec *restrict n, struct itimerspec *restrict old) {
	long long at, every;
	if (bad(t)) return -1;
	if (ns(&n->it_value, &at) || ns(&n->it_interval, &every)) { errno = EINVAL; return -1; }
	if (at) {
		if (!(fl & TIMER_ABSTIME)) at += __now(CLOCK_MONOTONIC);
		else if (real[t]) at += __now(CLOCK_MONOTONIC) - __now(CLOCK_REALTIME);
		// a time that's past is up at once
		if (at <= 0) at = 1;
	}
	return set(t, at, every, old);
}
int timer_gettime(timer_t t, struct itimerspec *now) { return bad(t) ? -1 : set(t, -1, 0, now); }
int timer_getoverrun(timer_t t) { return bad(t) ? -1 : __over[t]; }
int timer_delete(timer_t t) {
	if (bad(t) || set(t, 0, 0, NULL)) return -1;
	used[t] = 0;
	return 0;
}
