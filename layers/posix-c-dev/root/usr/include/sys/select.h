#ifndef _SYS_SELECT_H
#define _SYS_SELECT_H
#include <signal.h>
#include <time.h>
struct timeval { time_t tv_sec; suseconds_t tv_usec; };
#define FD_SETSIZE 1024
typedef struct { unsigned __b[FD_SETSIZE / 32]; } fd_set;
#define FD_SET(d, s) ((void)((s)->__b[(d) / 32] |= 1U << (d) % 32))
#define FD_CLR(d, s) ((void)((s)->__b[(d) / 32] &= ~(1U << (d) % 32)))
#define FD_ISSET(d, s) ((int)((s)->__b[(d) / 32] >> (d) % 32 & 1))
#define FD_ZERO(s) ((void)(*(s) = (fd_set){0}))
int select(int, fd_set *restrict, fd_set *restrict, fd_set *restrict, struct timeval *restrict);
int pselect(int, fd_set *restrict, fd_set *restrict, fd_set *restrict, const struct timespec *restrict, const sigset_t *restrict);
#endif
