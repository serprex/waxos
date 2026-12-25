#ifndef _THREADS_H
#define _THREADS_H
#include <sys/types.h>
#include <time.h>
#define thread_local _Thread_local
#define ONCE_FLAG_INIT { 0 }
#define TSS_DTOR_ITERATIONS 4
typedef pthread_t thrd_t;
typedef pthread_mutex_t mtx_t;
typedef pthread_cond_t cnd_t;
typedef pthread_key_t tss_t;
typedef pthread_once_t once_flag;
typedef int (*thrd_start_t)(void *);
typedef void (*tss_dtor_t)(void *);
enum { mtx_plain, mtx_recursive, mtx_timed };
enum { thrd_success, thrd_nomem, thrd_timedout, thrd_busy, thrd_error };
void call_once(once_flag *, void (*)(void));
int thrd_create(thrd_t *, thrd_start_t, void *), thrd_join(thrd_t, int *), thrd_detach(thrd_t), thrd_equal(thrd_t, thrd_t);
int thrd_sleep(const struct timespec *, struct timespec *);
thrd_t thrd_current(void);
_Noreturn void thrd_exit(int);
void thrd_yield(void);
int mtx_init(mtx_t *, int), mtx_lock(mtx_t *), mtx_trylock(mtx_t *), mtx_timedlock(mtx_t *restrict, const struct timespec *restrict), mtx_unlock(mtx_t *);
void mtx_destroy(mtx_t *);
int cnd_init(cnd_t *), cnd_wait(cnd_t *, mtx_t *), cnd_timedwait(cnd_t *restrict, mtx_t *restrict, const struct timespec *restrict), cnd_signal(cnd_t *), cnd_broadcast(cnd_t *);
void cnd_destroy(cnd_t *);
int tss_create(tss_t *, tss_dtor_t), tss_set(tss_t, void *);
void *tss_get(tss_t);
void tss_delete(tss_t);
#endif
