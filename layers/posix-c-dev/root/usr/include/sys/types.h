#ifndef _SYS_TYPES_H
#define _SYS_TYPES_H
#include <stddef.h>
typedef long ssize_t;
typedef int pid_t, uid_t, gid_t, id_t;
typedef unsigned mode_t, nlink_t;
typedef long long off_t, blkcnt_t, time_t, clock_t, suseconds_t;
typedef unsigned long long dev_t, ino_t, fsblkcnt_t, fsfilcnt_t;
typedef long blksize_t;
typedef int clockid_t, key_t, timer_t;
// <pthread.h>'s. All 0 is a new one of each that has an initializer
typedef struct __pthread *pthread_t;
typedef unsigned pthread_key_t;
typedef struct { _Atomic int __state; } pthread_once_t;
typedef _Atomic int pthread_spinlock_t;
typedef struct __mutex {
	_Atomic int __state; // 0 free, 1 taken, 2 taken & others may wait
	int __type, __robust, __shared, __deep;
	_Atomic pthread_t __by;
	struct __mutex *__next; // the next robust one its thread has
} pthread_mutex_t;
typedef struct { int __type, __robust, __shared; } pthread_mutexattr_t;
typedef struct { _Atomic int __turn, __waits; int __clock; } pthread_cond_t;
typedef struct { int __clock, __shared; } pthread_condattr_t;
typedef struct { _Atomic int __state, __waits; } pthread_rwlock_t; // -1 when it's locked to write, or how many read
typedef struct { int __shared; } pthread_rwlockattr_t;
typedef struct { pthread_mutex_t __lock; unsigned __all, __here; _Atomic int __turn, __waits; } pthread_barrier_t;
typedef struct { int __shared; } pthread_barrierattr_t;
typedef struct { void *__stack; size_t __size, __guard; int __detached, __prio; } pthread_attr_t;
#endif
