#ifndef _SYS_RESOURCE_H
#define _SYS_RESOURCE_H
#include <sys/time.h>
typedef unsigned long long rlim_t;
struct rlimit { rlim_t rlim_cur, rlim_max; };
#define RLIM_INFINITY 0xffffffffffffffffull
#define RLIM_SAVED_MAX RLIM_INFINITY
#define RLIM_SAVED_CUR RLIM_INFINITY
#define RLIMIT_CORE 0
#define RLIMIT_DATA 1
#define RLIMIT_FSIZE 2
#define RLIMIT_NOFILE 3
#define RLIMIT_STACK 4
#define RLIMIT_AS 5
#define RLIMIT_CPU 6
int getrlimit(int, struct rlimit *), setrlimit(int, const struct rlimit *);
#ifdef _XOPEN_SOURCE
#define RUSAGE_SELF 0
#define RUSAGE_CHILDREN (-1)
struct rusage { struct timeval ru_utime, ru_stime; };
int getrusage(int, struct rusage *);
#define PRIO_PROCESS 0
#define PRIO_PGRP 1
#define PRIO_USER 2
int getpriority(int, id_t), setpriority(int, id_t, int);
#endif
#endif
