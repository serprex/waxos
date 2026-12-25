// For the threads of one process, so there are none with names
#ifndef _SEMAPHORE_H
#define _SEMAPHORE_H
#include <time.h>
typedef struct { _Atomic int __n, __waits; } sem_t;
int sem_init(sem_t *, int, unsigned), sem_destroy(sem_t *);
int sem_wait(sem_t *), sem_trywait(sem_t *), sem_post(sem_t *);
int sem_timedwait(sem_t *restrict, const struct timespec *restrict), sem_clockwait(sem_t *restrict, clockid_t, const struct timespec *restrict);
int sem_getvalue(sem_t *restrict, int *restrict);
#endif
