// C's own names for what pthread.c has
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <threads.h>

static int as(int e) { return !e ? thrd_success : e == EBUSY ? thrd_busy : e == ETIMEDOUT ? thrd_timedout : thrd_error; }

typedef struct { int (*f)(void *); void *x; } Start;
static void *run(void *p) {
	Start s = *(Start *)p;
	free(p);
	return (void *)(intptr_t)s.f(s.x);
}
int thrd_create(thrd_t *t, thrd_start_t f, void *x) {
	Start *s = malloc(sizeof *s);
	if (!s) return thrd_nomem;
	*s = (Start){ f, x };
	int e = pthread_create(t, NULL, run, s);
	if (e) free(s);
	return e == EAGAIN ? thrd_nomem : as(e);
}
_Noreturn void thrd_exit(int n) { pthread_exit((void *)(intptr_t)n); }
int thrd_join(thrd_t t, int *n) {
	void *r;
	int e = pthread_join(t, &r);
	if (!e && n) *n = (int)(intptr_t)r;
	return as(e);
}
int thrd_detach(thrd_t t) { return as(pthread_detach(t)); }
int thrd_equal(thrd_t a, thrd_t b) { return a == b; }
thrd_t thrd_current(void) { return pthread_self(); }
void thrd_yield(void) { sched_yield(); }
int thrd_sleep(const struct timespec *t, struct timespec *left) {
	int e = clock_nanosleep(CLOCK_MONOTONIC, 0, t, left);
	return !e ? 0 : e == EINTR ? -1 : -2;
}
void call_once(once_flag *o, void (*f)(void)) { pthread_once(o, f); }

int mtx_init(mtx_t *m, int type) {
	*m = (mtx_t){ .__type = type & mtx_recursive ? PTHREAD_MUTEX_RECURSIVE : PTHREAD_MUTEX_NORMAL };
	return thrd_success;
}
void mtx_destroy(mtx_t *m) { pthread_mutex_destroy(m); }
int mtx_lock(mtx_t *m) { return as(pthread_mutex_lock(m)); }
int mtx_trylock(mtx_t *m) { return as(pthread_mutex_trylock(m)); }
int mtx_timedlock(mtx_t *restrict m, const struct timespec *restrict t) { return as(pthread_mutex_timedlock(m, t)); }
int mtx_unlock(mtx_t *m) { return as(pthread_mutex_unlock(m)); }

int cnd_init(cnd_t *c) { return as(pthread_cond_init(c, NULL)); }
void cnd_destroy(cnd_t *c) { pthread_cond_destroy(c); }
int cnd_wait(cnd_t *c, mtx_t *m) { return as(pthread_cond_wait(c, m)); }
int cnd_timedwait(cnd_t *restrict c, mtx_t *restrict m, const struct timespec *restrict t) { return as(pthread_cond_timedwait(c, m, t)); }
int cnd_signal(cnd_t *c) { return as(pthread_cond_signal(c)); }
int cnd_broadcast(cnd_t *c) { return as(pthread_cond_broadcast(c)); }

int tss_create(tss_t *k, tss_dtor_t f) { return as(pthread_key_create(k, f)); }
int tss_set(tss_t k, void *v) { return as(pthread_setspecific(k, v)); }
void *tss_get(tss_t k) { return pthread_getspecific(k); }
void tss_delete(tss_t k) { pthread_key_delete(k); }
