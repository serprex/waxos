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
#endif
