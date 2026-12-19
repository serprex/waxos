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
int clock_nanosleep(clockid_t c, int fl, const struct timespec *t, struct timespec *left) {
	if (t->tv_nsec < 0 || t->tv_nsec > 999999999 || t->tv_sec < 0) return EINVAL;
	// a subscription to a clock, see poll in host/src/wasi.rs
	struct { long long data; char type; int id; long long time, prec; short abs; } s = { 0, 0, c, t->tv_sec * 1000000000 + t->tv_nsec, 0, (fl & TIMER_ABSTIME) != 0 };
	char ev[32];
	int n;
	(void)left;
	return __wasi_poll_oneoff(&s, ev, 1, &n);
}
int nanosleep(const struct timespec *t, struct timespec *left) { return __ret(clock_nanosleep(CLOCK_MONOTONIC, 0, t, left)); }
unsigned sleep(unsigned n) { nanosleep(&(struct timespec){ n }, NULL); return 0; }
double difftime(time_t a, time_t b) { return a - b; }

// Days from 1970 to the 1st of March of year y, & more days
static long long days(long long y, int m) {
	// years start in March, so a leap day comes last
	y += m / 12;
	m %= 12;
	if (m < 0) { m += 12; y--; }
	if (m < 2) { m += 12; y--; }
	long long era = (y >= 0 ? y : y - 399) / 400, in = y - era * 400;
	return era * 146097 + in * 365 + in / 4 - in / 100 + ((m - 2) * 153 + 2) / 5 - 719468;
}
struct tm *gmtime_r(const time_t *restrict p, struct tm *restrict t) {
	long long d = *p / 86400, s = *p % 86400;
	if (s < 0) { s += 86400; d--; }
	if (d > 780000000000ll || d < -780000000000ll) { errno = EOVERFLOW; return NULL; }
	long long z = d + 719468, era = (z >= 0 ? z : z - 146096) / 146097;
	int in = z - era * 146097;
	int y = (in - in / 1460 + in / 36524 - in / 146096) / 365;
	int yd = in - (365 * y + y / 4 - y / 100), m = (5 * yd + 2) / 153;
	memset(t, 0, sizeof *t);
	t->tm_mday = yd - (153 * m + 2) / 5 + 1;
	t->tm_mon = m < 10 ? m + 2 : m - 10;
	long long year = y + era * 400 + (m >= 10);
	t->tm_year = year - 1900;
	t->tm_yday = d - days(year, 0);
	t->tm_wday = ((d + 4) % 7 + 7) % 7;
	t->tm_hour = s / 3600;
	t->tm_min = s / 60 % 60;
	t->tm_sec = s % 60;
	t->tm_zone = "UTC";
	return t;
}
static struct tm tm;
struct tm *gmtime(const time_t *p) { return gmtime_r(p, &tm); }
struct tm *localtime_r(const time_t *restrict p, struct tm *restrict t) { return gmtime_r(p, t); }
struct tm *localtime(const time_t *p) { return gmtime_r(p, &tm); }
time_t mktime(struct tm *t) {
	time_t r = (days(t->tm_year + 1900ll, t->tm_mon) + t->tm_mday - 1) * 86400 + t->tm_hour * 3600ll + t->tm_min * 60ll + t->tm_sec;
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

// The ISO 8601 week, & its year
static int isoweek(const struct tm *t, int *year) {
	int wd = (t->tm_wday + 6) % 7, w = (t->tm_yday - wd + 10) / 7, y = t->tm_year + 1900;
	#define LEAP(y) (((y) % 4 == 0 && (y) % 100 != 0) || (y) % 400 == 0)
	if (w < 1) {
		y--;
		w = (t->tm_yday + 365 + LEAP(y) - wd + 10) / 7;
	} else if (w == 53 && t->tm_yday - wd + 3 >= 365 + LEAP(y)) { w = 1; y++; }
	*year = y;
	return w;
}
size_t strftime(char *restrict s, size_t max, const char *restrict f, const struct tm *restrict t) {
	size_t n = 0;
	for (; *f; f++) {
		char b[100];
		const char *p = b, *sub = NULL;
		if (*f != '%') { b[0] = *f; b[1] = 0; }
		else {
			int y = t->tm_year + 1900, h = (t->tm_hour + 11) % 12 + 1, iy;
			f++;
			if (*f == 'E' || *f == 'O') f++;
			*b = 0;
			switch (*f) {
			case 'a': sprintf(b, "%.3s", dn[t->tm_wday % 7]); break;
			case 'A': p = dn[t->tm_wday % 7]; break;
			case 'b': case 'h': sprintf(b, "%.3s", mn[t->tm_mon % 12]); break;
			case 'B': p = mn[t->tm_mon % 12]; break;
			case 'c': sub = "%a %b %e %H:%M:%S %Y"; break;
			case 'C': sprintf(b, "%02d", y / 100); break;
			case 'd': sprintf(b, "%02d", t->tm_mday); break;
			case 'D': case 'x': sub = "%m/%d/%y"; break;
			case 'e': sprintf(b, "%2d", t->tm_mday); break;
			case 'F': sub = "%Y-%m-%d"; break;
			case 'g': isoweek(t, &iy); sprintf(b, "%02d", iy % 100); break;
			case 'G': isoweek(t, &iy); sprintf(b, "%d", iy); break;
			case 'H': sprintf(b, "%02d", t->tm_hour); break;
			case 'I': sprintf(b, "%02d", h); break;
			case 'j': sprintf(b, "%03d", t->tm_yday + 1); break;
			case 'm': sprintf(b, "%02d", t->tm_mon + 1); break;
			case 'M': sprintf(b, "%02d", t->tm_min); break;
			case 'n': p = "\n"; break;
			case 'p': p = t->tm_hour < 12 ? "AM" : "PM"; break;
			case 'r': sub = "%I:%M:%S %p"; break;
			case 'R': sub = "%H:%M"; break;
			case 's': sprintf(b, "%lld", mktime(&(struct tm){ .tm_year = t->tm_year, .tm_mon = t->tm_mon, .tm_mday = t->tm_mday, .tm_hour = t->tm_hour, .tm_min = t->tm_min, .tm_sec = t->tm_sec })); break;
			case 'S': sprintf(b, "%02d", t->tm_sec); break;
			case 't': p = "\t"; break;
			case 'T': case 'X': sub = "%H:%M:%S"; break;
			case 'u': sprintf(b, "%d", t->tm_wday ? t->tm_wday : 7); break;
			case 'U': sprintf(b, "%02d", (t->tm_yday + 7 - t->tm_wday) / 7); break;
			case 'V': sprintf(b, "%02d", isoweek(t, &iy)); break;
			case 'w': sprintf(b, "%d", t->tm_wday); break;
			case 'W': sprintf(b, "%02d", (t->tm_yday + 7 - (t->tm_wday + 6) % 7) / 7); break;
			case 'y': sprintf(b, "%02d", y % 100); break;
			case 'Y': sprintf(b, "%d", y); break;
			case 'z': p = "+0000"; break;
			case 'Z': p = "UTC"; break;
			case '%': p = "%"; break;
			case 0: f--; break;
			}
		}
		if (sub) { strftime(b, sizeof b, sub, t); p = b; }
		size_t k = strlen(p);
		if (n + k >= max) return 0;
		memcpy(s + n, p, k);
		n += k;
	}
	if (max) s[n] = 0;
	return n;
}
