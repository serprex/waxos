#ifndef _SEMAPHORE_H
#define _SEMAPHORE_H
#include <fcntl.h>
#include <time.h>
typedef struct { _Atomic int __n, __waits; } sem_t;
#define SEM_FAILED ((sem_t *)0)
int sem_init(sem_t *, int, unsigned), sem_destroy(sem_t *);
sem_t *sem_open(const char *, int, ...);
int sem_close(sem_t *), sem_unlink(const char *);
int sem_wait(sem_t *), sem_trywait(sem_t *), sem_post(sem_t *);
int sem_timedwait(sem_t *restrict, const struct timespec *restrict), sem_clockwait(sem_t *restrict, clockid_t, const struct timespec *restrict);
int sem_getvalue(sem_t *restrict, int *restrict);
#endif
