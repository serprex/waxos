// The time zone is always UTC
#include "wax.h"
#include <time.h>
#include <sys/time.h>
#include <stdio.h>
#include <string.h>

char *tzname[2] = { "UTC", "UTC" };
long timezone;
int daylight;
void tzset(void) {}

long long __now(int c) {
	unsigned long long t;
	return __wasi_clock_time_get(c, 1, &t) ? -1 : (long long)t;
}
time_t time(time_t *p) {
	time_t t = __now(0) / 1000000000;
	if (p) *p = t;
	return t;
}
clock_t clock(void) {
	unsigned long long v[4];
	return __wax_times(v) ? -1 : (clock_t)((v[0] + v[1]) / 1000);
}
int clock_gettime(clockid_t c, struct timespec *t) {
	unsigned long long n;
	if (__ret(__wasi_clock_time_get(c, 1, &n))) return -1;
	*t = (struct timespec){ n / 1000000000, n % 1000000000 };
	return 0;
}
int clock_getres(clockid_t c, struct timespec *t) {
	unsigned long long n;
	if (__ret(__wasi_clock_res_get(c, &n))) return -1;
	if (t) *t = (struct timespec){ n / 1000000000, n % 1000000000 };
	return 0;
}
int timespec_get(struct timespec *t, int base) { return base == TIME_UTC && !clock_gettime(0, t) ? base : 0; }
int gettimeofday(struct timeval *restrict t, void *restrict z) {
	long long n = __now(0);
	(void)z;
	*t = (struct timeval){ n / 1000000000, n % 1000000000 / 1000 };
	return 0;
}
int clock_settime(clockid_t c, const struct timespec *t) {
	(void)t;
	return __ret(c == CLOCK_REALTIME ? EPERM : EINVAL);
}
// The CPU time of other programs can't be asked for
int clock_getcpuclockid(pid_t p, clockid_t *c) {
	if (p && p != __wax_getpid()) return __wax_kill(p, 0) ? ESRCH : EPERM;
	*c = CLOCK_PROCESS_CPUTIME_ID;
	return 0;
}
int clock_nanosleep(clockid_t c, int fl, const struct timespec *t, struct timespec *left) {
	if (t->tv_nsec < 0 || t->tv_nsec > 999999999 || t->tv_sec < 0 || c == CLOCK_THREAD_CPUTIME_ID) return EINVAL;
	if (c != CLOCK_REALTIME && c != CLOCK_MONOTONIC) return ENOTSUP;
	long long at = t->tv_sec > 8000000000 ? 8000000000000000000 : t->tv_sec * 1000000000 + t->tv_nsec;
	if (!(fl & TIMER_ABSTIME)) at += __now(c = CLOCK_MONOTONIC);
	Sub s = { .id = c, .time = at, .abs = 1 };
	Event ev;
	int n, e;
	POINT(e, 0, __wasi_poll_oneoff(&s, &ev, 1, &n));
	if (e == EINTR && left && !(fl & TIMER_ABSTIME)) {
		at -= __now(CLOCK_MONOTONIC);
		if (at < 0) at = 0;
		*left = (struct timespec){ at / 1000000000, at % 1000000000 };
	}
	if (e == ECANCELED) __cancel(1);
	return e;
}
int nanosleep(const struct timespec *t, struct timespec *left) { return __ret(clock_nanosleep(CLOCK_MONOTONIC, 0, t, left)); }
unsigned sleep(unsigned n) {
	struct timespec t = { n };
	return nanosleep(&t, &t) ? t.tv_sec : 0;
}
double difftime(time_t a, time_t b) { return a - b; }

// in strftime.wa
long long __days(long long year, long long month, long long day);
void __settm(struct tm *t, long long time);
int __strftime(char *s, char *end, const char *f, const struct tm *t);

struct tm *gmtime_r(const time_t *restrict p, struct tm *restrict t) {
	long long d = *p / 86400;
	if (d > 780000000000ll || d < -780000000000ll) { errno = EOVERFLOW; return NULL; }
	memset(t, 0, sizeof *t);
	__settm(t, *p);
	t->tm_zone = "UTC";
	return t;
}
static struct tm tm;
struct tm *gmtime(const time_t *p) { return gmtime_r(p, &tm); }
struct tm *localtime_r(const time_t *restrict p, struct tm *restrict t) { return gmtime_r(p, t); }
struct tm *localtime(const time_t *p) { return gmtime_r(p, &tm); }
time_t mktime(struct tm *t) {
	int m = t->tm_mon % 12, y = t->tm_mon / 12;
	if (m < 0) { m += 12; y--; }
	time_t r = (__days(t->tm_year + 1900ll + y, m + 1, 1) + t->tm_mday - 1) * 86400 + t->tm_hour * 3600ll + t->tm_min * 60ll + t->tm_sec;
	return gmtime_r(&r, t) ? r : -1;
}
time_t timegm(struct tm *t) { return mktime(t); }

static const char dn[7][10] = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };
static const char mn[12][10] = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
char *asctime_r(const struct tm *restrict t, char *restrict b) {
	sprintf(b, "%.3s %.3s%3d %.2d:%.2d:%.2d %d\n", t->tm_wday >= 0 && t->tm_wday < 7 ? dn[t->tm_wday] : "???",
		t->tm_mon >= 0 && t->tm_mon < 12 ? mn[t->tm_mon] : "???", t->tm_mday, t->tm_hour, t->tm_min, t->tm_sec, 1900 + t->tm_year);
	return b;
}
static char ascbuf[64];
char *asctime(const struct tm *t) { return asctime_r(t, ascbuf); }
char *ctime_r(const time_t *p, char *b) { struct tm t; return gmtime_r(p, &t) ? asctime_r(&t, b) : NULL; }
char *ctime(const time_t *p) { return ctime_r(p, ascbuf); }

size_t strftime(char *restrict s, size_t max, const char *restrict f, const struct tm *restrict t) {
	if (!max) return 0;
	int n = __strftime(s, s + max - 1, f, t);
	if (n < 0) return 0;
	s[n] = 0;
	return n;
}
