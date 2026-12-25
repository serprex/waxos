// Semaphores. These don't need pthread.c, so a program with only one thread can share them with another
#include "wax.h"
#include <limits.h>
#include <semaphore.h>
#include <stdatomic.h>

// Waits while the int at a is v, until a time or for good with 0. Gives 0, EAGAIN if it wasn't v, ETIMEDOUT, EINTR after a signal's handler, or ECANCELED when the thread is to end
int __point(_Atomic int *a, int v, long long until) {
	int e;
	POINT(e, 1, __wax_thread_wait(a, v, until));
	return e;
}
// t by clock c as that wants it. Gives an errno
int __time_of(clockid_t c, const struct timespec *t, long long *at) {
	if ((c != CLOCK_REALTIME && c != CLOCK_MONOTONIC) || t->tv_nsec < 0 || t->tv_nsec > 999999999) return EINVAL;
	*at = t->tv_sec < 0 ? 0 : t->tv_sec > 4000000000 ? 4000000000000000000 : t->tv_sec * 1000000000 + t->tv_nsec;
	if (c == CLOCK_REALTIME) *at += __now(CLOCK_MONOTONIC) - __now(CLOCK_REALTIME);
	if (*at <= 0) *at = 1;
	return 0;
}

int sem_init(sem_t *s, int shared, unsigned n) {
	if (n > SEM_VALUE_MAX) { errno = EINVAL; return -1; }
	*s = (sem_t){ n };
	return 0;
}
int sem_destroy(sem_t *s) { return 0; }
int sem_getvalue(sem_t *restrict s, int *restrict n) { *n = s->__n; return 0; }
int sem_trywait(sem_t *s) {
	int n = s->__n;
	while (n) if (atomic_compare_exchange_weak(&s->__n, &n, n - 1)) return 0;
	errno = EAGAIN;
	return -1;
}
int sem_clockwait(sem_t *restrict s, clockid_t c, const struct timespec *restrict t) {
	long long at = 0;
	int e = 0, was = errno;
	if (__cancel) __cancel(1);
	if (!sem_trywait(s)) return 0;
	if (t && (e = __time_of(c, t, &at))) return __ret(e);
	s->__waits++;
	while (sem_trywait(s)) {
		e = __point(&s->__n, 0, at);
		if (e == ETIMEDOUT || e == EINTR || e == ECANCELED) break;
		e = 0;
	}
	s->__waits--;
	errno = was;
	return __ret(e);
}
int sem_timedwait(sem_t *restrict s, const struct timespec *restrict t) { return sem_clockwait(s, CLOCK_REALTIME, t); }
int sem_wait(sem_t *s) { return sem_clockwait(s, 0, NULL); }
// A signal's handler can call this
int sem_post(sem_t *s) {
	int n = s->__n;
	do if (n == SEM_VALUE_MAX) { errno = EOVERFLOW; return -1; }
	while (!atomic_compare_exchange_weak(&s->__n, &n, n + 1));
	if (s->__waits) __wax_thread_wake(&s->__n, 1);
	return 0;
}
