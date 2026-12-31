int pthread_mutexattr_getpshared(const pthread_mutexattr_t *restrict, int *restrict), pthread_mutexattr_setpshared(pthread_mutexattr_t *, int);
int pthread_condattr_getpshared(const pthread_condattr_t *restrict, int *restrict), pthread_condattr_setpshared(pthread_condattr_t *, int);
int pthread_rwlockattr_getpshared(const pthread_rwlockattr_t *restrict, int *restrict), pthread_rwlockattr_setpshared(pthread_rwlockattr_t *, int);
int pthread_barrierattr_getpshared(const pthread_barrierattr_t *restrict, int *restrict), pthread_barrierattr_setpshared(pthread_barrierattr_t *, int);
