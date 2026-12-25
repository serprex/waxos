// candle.sh puts this first in each .c file: what Redis has from GNU C, or from headers that include others
#ifndef WAXOS_H
#define WAXOS_H
#include <errno.h>
#include <strings.h>
#include <sys/time.h>
#include <sys/types.h>
#include <time.h>
#define AF_LOCAL AF_UNIX
#define ESOCKTNOSUPPORT EPROTONOSUPPORT
#define EPFNOSUPPORT EAFNOSUPPORT
#define CROARING_IS_BIG_ENDIAN 0
#define CROARING_ATOMIC_IMPL CROARING_ATOMIC_IMPL_C
#define __restrict__ restrict
#define __thread _Thread_local
#define __attribute__(x)
#define __builtin_unreachable() __asm__(void, "unreachable")
#define __builtin_popcount(x) __asm__(int, "i32.popcnt", (int)(x))
#define __builtin_popcountll(x) ((int)__asm__(long long, "i64.popcnt", (long long)(x)))
#define __builtin_clz(x) __asm__(int, "i32.clz", (int)(x))
#define __builtin_clzll(x) ((int)__asm__(long long, "i64.clz", (long long)(x)))
#define __builtin_clzl(x) __builtin_clz(x)
#define __builtin_ctzl(x) __builtin_ctz(x)
#define __builtin_ctz(x) __asm__(int, "i32.ctz", (int)(x))
#define __builtin_ctzll(x) ((int)__asm__(long long, "i64.ctz", (long long)(x)))
static inline int usleep(unsigned us) { return nanosleep(&(struct timespec){ us / 1000000, us % 1000000 * 1000 }, NULL); }
// Issue 8 took setitimer out. The watchdog uses it, & has one timer
#define ITIMER_REAL 0
struct itimerval { struct timeval it_interval, it_value; };
static inline int setitimer(int which, const struct itimerval *new, struct itimerval *old) {
	static timer_t t;
	static int made;
	if (!made && timer_create(CLOCK_MONOTONIC, NULL, &t)) return -1;
	made = 1;
	struct itimerspec s = { { new->it_interval.tv_sec, new->it_interval.tv_usec * 1000 }, { new->it_value.tv_sec, new->it_value.tv_usec * 1000 } };
	return timer_settime(t, 0, &s, NULL);
}
#endif
