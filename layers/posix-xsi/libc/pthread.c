// posix-c-dev's threads, with locks that processes share. Most work as they are in shared memory. What doesn't is a mutex that has to know its
// owner, recursive, error-checking or robust, as pthread_self() is only an address in one process. For those __state is the owner's pid, so there is
// no moment when one is taken & nobody knows by whom, & each thread has a list of its own.
// Who waits for a robust one looks now & then whether that process is still there, as semop does. One that calls exec has it till it ends
#define pthread_mutex_init plain_init
#define pthread_mutex_lock plain_lock
#define pthread_mutex_trylock plain_trylock
#define pthread_mutex_clocklock plain_clocklock
#define pthread_mutex_timedlock plain_timedlock
#define pthread_mutex_unlock plain_unlock
#define pthread_mutex_consistent plain_consistent
#define pthread_cond_wait plain_wait
#define pthread_cond_clockwait plain_clockwait
#define pthread_cond_timedwait plain_timedwait
#define pthread_spin_init plain_spin_init
#include "../../posix-c-dev/libc/pthread.c"
#undef pthread_mutex_init
#undef pthread_mutex_lock
#undef pthread_mutex_trylock
#undef pthread_mutex_clocklock
#undef pthread_mutex_timedlock
#undef pthread_mutex_unlock
#undef pthread_mutex_consistent
#undef pthread_cond_wait
#undef pthread_cond_clockwait
#undef pthread_cond_timedwait
#undef pthread_spin_init
#include <unistd.h>
#include "ipc.h"

enum { MORE = INT_MIN };         // in __state: others may wait
enum { LOOK = 100, LAST = 3 };   // ms: how often who waits looks, & how long a process that was killed may still run on another core
#define OWNED(m) ((m)->__shared && ((m)->__type || (m)->__robust))

// Those this thread has. A forked child has none of its parent's
static _Thread_local struct { int pid; pthread_mutex_t *first; } held;

static long long after(int ms) { return __now(CLOCK_MONOTONIC) + ms * 1000000ll; }
// Where m is in held, or its end
static pthread_mutex_t **place(pthread_mutex_t *m) {
	int me = getpid();
	if (held.pid != me) { held.pid = me; held.first = NULL; }
	pthread_mutex_t **p = &held.first;
	while (*p && *p != m) p = &(*p)->__next;
	return p;
}
static void leave(pthread_mutex_t *m) {
	// after this it may be gone
	if (atomic_exchange(&m->__state, 0) & MORE) WAKE(&m->__state, 1);
}
static void ending(void) {
	place(NULL);
	for (pthread_mutex_t *m = held.first, *next; m; m = next) {
		next = m->__next;
		if (!m->__robust) continue;
		m->__robust = DIED;
		leave(m);
	}
	held.first = NULL;
}
// As pthread_mutex_clocklock. With wait 0 it gives EBUSY, & with c -1 it waits for good
static int take(pthread_mutex_t *m, int wait, clockid_t c, const struct timespec *t) {
	int me = getpid(), more = 0, s = 0, e;
	long long until = 0, look;
	if (*place(m)) {
		if (m->__type != PTHREAD_MUTEX_RECURSIVE) return wait ? EDEADLK : EBUSY;
		if (m->__deep == INT_MAX) return EAGAIN;
		m->__deep++;
		return 0;
	}
	while (s || !atomic_compare_exchange_strong(&m->__state, &s, me | more)) {
		int by = s & ~MORE;
		if (m->__robust && by != me && !__ipc_alive(by)) {
			look = after(LAST);
			while ((e = await(&m->__state, s, look)) == EINTR || !e) ;
			if (e == ETIMEDOUT && atomic_compare_exchange_strong(&m->__state, &s, me | (s & MORE))) {
				if (m->__robust != LOST) m->__robust = DIED;
				break;
			}
		} else if (!wait) return EBUSY;
		else if (c >= 0 && !until && (e = __time_of(c, t, &until))) return e;
		else if (s & MORE || atomic_compare_exchange_strong(&m->__state, &s, s | MORE)) {
			more = MORE;
			look = m->__robust ? after(LOOK) : 0;
			int last = until && (!look || until < look);
			if (await(&m->__state, s | MORE, last ? until : look) == ETIMEDOUT && last) return ETIMEDOUT;
		}
		s = m->__state;
	}
	if (m->__robust == LOST) { leave(m); return ENOTRECOVERABLE; }
	m->__deep = 0;
	m->__next = held.first;
	held.first = m;
	if (m->__robust) __ending = ending;
	return m->__robust == DIED ? EOWNERDEAD : 0;
}

int pthread_mutex_init(pthread_mutex_t *restrict m, const pthread_mutexattr_t *restrict a) {
	plain_init(m, a);
	if (a) m->__shared = a->__shared;
	return 0;
}
int pthread_mutex_lock(pthread_mutex_t *m) { return OWNED(m) ? take(m, 1, -1, NULL) : plain_lock(m); }
int pthread_mutex_trylock(pthread_mutex_t *m) { return OWNED(m) ? take(m, 0, -1, NULL) : plain_trylock(m); }
int pthread_mutex_clocklock(pthread_mutex_t *restrict m, clockid_t c, const struct timespec *restrict t) {
	if (!OWNED(m)) return plain_clocklock(m, c, t);
	return c < 0 ? EINVAL : take(m, 1, c, t);
}
int pthread_mutex_timedlock(pthread_mutex_t *restrict m, const struct timespec *restrict t) { return pthread_mutex_clocklock(m, CLOCK_REALTIME, t); }
int pthread_mutex_unlock(pthread_mutex_t *m) {
	if (!OWNED(m)) return plain_unlock(m);
	pthread_mutex_t **p = place(m);
	if (!*p) return EPERM;
	if (m->__deep) { m->__deep--; return 0; }
	*p = m->__next;
	if (m->__robust == DIED) m->__robust = LOST;
	leave(m);
	return 0;
}
int pthread_mutex_consistent(pthread_mutex_t *m) {
	if (!OWNED(m)) return plain_consistent(m);
	if (m->__robust != DIED || !*place(m)) return EINVAL;
	m->__robust = PTHREAD_MUTEX_ROBUST;
	return 0;
}

// cond, with the functions above
static int condshared(pthread_cond_t *c, pthread_mutex_t *m, long long until) {
	c->__waits++;
	int turn = c->__turn, e = pthread_mutex_unlock(m);
	if (!e) e = __point(&c->__turn, turn, until);
	c->__waits--;
	if (e == EPERM) return e;
	int l = pthread_mutex_lock(m);
	if (e == ECANCELED) pthread_testcancel();
	return l ? l : e == ETIMEDOUT ? e : 0;
}
int pthread_cond_wait(pthread_cond_t *restrict c, pthread_mutex_t *restrict m) { return OWNED(m) ? condshared(c, m, 0) : plain_wait(c, m); }
int pthread_cond_clockwait(pthread_cond_t *restrict c, pthread_mutex_t *restrict m, clockid_t clock, const struct timespec *restrict t) {
	long long at;
	if (!OWNED(m)) return plain_clockwait(c, m, clock, t);
	int e = __time_of(clock, t, &at);
	return e ? e : condshared(c, m, at);
}
int pthread_cond_timedwait(pthread_cond_t *restrict c, pthread_mutex_t *restrict m, const struct timespec *restrict t) { return pthread_cond_clockwait(c, m, c->__clock, t); }

int pthread_spin_init(pthread_spinlock_t *l, int shared) {
	return shared == PTHREAD_PROCESS_SHARED || shared == PTHREAD_PROCESS_PRIVATE ? plain_spin_init(l, PTHREAD_PROCESS_PRIVATE) : EINVAL;
}

static int set(int *at, int n) {
	if (n != PTHREAD_PROCESS_PRIVATE && n != PTHREAD_PROCESS_SHARED) return EINVAL;
	*at = n;
	return 0;
}
int pthread_mutexattr_getpshared(const pthread_mutexattr_t *restrict a, int *restrict n) { *n = a->__shared; return 0; }
int pthread_mutexattr_setpshared(pthread_mutexattr_t *a, int n) { return set(&a->__shared, n); }
int pthread_condattr_getpshared(const pthread_condattr_t *restrict a, int *restrict n) { *n = a->__shared; return 0; }
int pthread_condattr_setpshared(pthread_condattr_t *a, int n) { return set(&a->__shared, n); }
int pthread_rwlockattr_getpshared(const pthread_rwlockattr_t *restrict a, int *restrict n) { *n = a->__shared; return 0; }
int pthread_rwlockattr_setpshared(pthread_rwlockattr_t *a, int n) { return set(&a->__shared, n); }
int pthread_barrierattr_getpshared(const pthread_barrierattr_t *restrict a, int *restrict n) { *n = a->__shared; return 0; }
int pthread_barrierattr_setpshared(pthread_barrierattr_t *a, int n) { return set(&a->__shared, n); }
