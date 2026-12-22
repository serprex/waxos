// strptime & getdate. The locales are C & C.UTF-8, & times are UTC
#include <time.h>
#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

static const char days[7][10] = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };
static const char months[12][10] = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };

// What was read: which fields, & those that only mean something with another
enum { WDAY = 1, MON = 2, MDAY = 4, YEAR = 8, HOUR = 16, MIN = 32, SEC = 64, YDAY = 128 };
typedef struct { int got, cent, yy, pm, hour12; } Got;

static const char *blanks(const char *s) { while (isspace((unsigned char)*s)) s++; return s; }

// Which of n names s starts with, whole or its first 3 letters. Moves *s past it
static int name(const char **s, const char (*list)[10], int n) {
	for (int i = 0; i < n; i++) {
		size_t l = strlen(list[i]);
		if (strncasecmp(*s, list[i], l)) l = 3;
		if (strncasecmp(*s, list[i], l)) continue;
		*s += l;
		return i;
	}
	return -1;
}
// A number of at most w digits, from lo to hi. With sign it may have one
static int num(const char **s, int w, long long lo, long long hi, int sign, long long *v) {
	const char *p = *s;
	int neg = 0, n = 0;
	*v = 0;
	if (sign && (*p == '+' || *p == '-')) neg = *p++ == '-';
	for (; n < w && isdigit((unsigned char)*p); n++) {
		if (*v > (hi < 0 ? 0 : hi) + 9) return 0;
		*v = *v * 10 + *p++ - '0';
	}
	if (neg) *v = -*v;
	*s = p;
	return n && *v >= lo && *v <= hi;
}
// loose is for getdate, where blanks don't count
static const char *parse(const char *s, const char *f, struct tm *t, Got *g, int loose) {
	for (; *f; f++) {
		long long v;
		int w = 0, *to = NULL;
		if (isspace((unsigned char)*f)) { s = blanks(s); continue; }
		if (loose) s = blanks(s);
		if (*f != '%') {
			if (loose ? tolower((unsigned char)*f) != tolower((unsigned char)*s) : *f != *s) return NULL;
			s++;
			continue;
		}
		f++;
		if (*f == '0' || *f == '+') f++;
		while (isdigit((unsigned char)*f)) w = w * 10 + *f++ - '0';
		if (*f == 'E' || *f == 'O') f++;
		// strftime puts blanks before a short number
		if (*f && strchr("CdegGHIjklmMsSuUVwWyY", *f)) s = blanks(s);
		const char *sub = NULL;
		switch (*f) {
		case '%': if (*s++ != '%') return NULL; break;
		case 'n': case 't': s = blanks(s); break;
		case 'a': case 'A': if ((t->tm_wday = name(&s, days, 7)) < 0) return NULL; g->got |= WDAY; break;
		case 'b': case 'B': case 'h': if ((t->tm_mon = name(&s, months, 12)) < 0) return NULL; g->got |= MON; break;
		case 'c': sub = "%a %b %e %H:%M:%S %Y"; break;
		case 'D': case 'x': sub = "%m/%d/%y"; break;
		case 'R': sub = "%H:%M"; break;
		case 'T': case 'X': sub = "%H:%M:%S"; break;
		case 'r': sub = "%I:%M:%S %p"; break;
		case 'F': {
			// a width is for all of it
			const char *e = s;
			char part[32];
			size_t n;
			s = blanks(s);
			if (*s == '+' || *s == '-') e = s + 1; else e = s;
			while (isdigit((unsigned char)*e) || *e == '-') e++;
			n = e - s;
			if (w && n > (size_t)w) n = w;
			if (n >= sizeof part) return NULL;
			memcpy(part, s, n);
			part[n] = 0;
			const char *r = parse(part, "%12Y-%m-%d", t, g, 0);
			if (!r) return NULL;
			s += r - part;
			break;
		}
		case 'C': if (!num(&s, w ? w : 2, -99, 99999999, 1, &v)) return NULL; g->cent = v; g->got |= YEAR; g->yy |= 0x100; break;
		case 'y': if (!num(&s, 2, 0, 99, 1, &v)) return NULL; g->yy = (g->yy & 0x100) | 0x200 | v; g->got |= YEAR; break;
		case 'Y':
			if (!num(&s, w ? w : 4, -2147481748ll, 2147483647, 1, &v)) return NULL;
			t->tm_year = v - 1900;
			g->yy = 0;
			g->got |= YEAR;
			break;
		case 'd': case 'e': if (!num(&s, 2, 1, 31, 0, &v)) return NULL; to = &t->tm_mday; g->got |= MDAY; break;
		case 'H': if (!num(&s, 2, 0, 23, 0, &v)) return NULL; to = &t->tm_hour; g->got |= HOUR; g->hour12 = 0; break;
		case 'I': if (!num(&s, 2, 1, 12, 0, &v)) return NULL; to = &t->tm_hour; g->got |= HOUR; g->hour12 = 1; break;
		case 'j': if (!num(&s, 3, 1, 366, 0, &v)) return NULL; v--; to = &t->tm_yday; g->got |= YDAY; break;
		case 'm': if (!num(&s, 2, 1, 12, 0, &v)) return NULL; v--; to = &t->tm_mon; g->got |= MON; break;
		case 'M': if (!num(&s, 2, 0, 59, 0, &v)) return NULL; to = &t->tm_min; g->got |= MIN; break;
		case 'S': if (!num(&s, 2, 0, 60, 0, &v)) return NULL; to = &t->tm_sec; g->got |= SEC; break;
		case 'u': if (!num(&s, 1, 1, 7, 0, &v)) return NULL; v %= 7; to = &t->tm_wday; g->got |= WDAY; break;
		case 'w': if (!num(&s, 1, 0, 6, 0, &v)) return NULL; to = &t->tm_wday; g->got |= WDAY; break;
		case 'p':
			s = blanks(s);
			if (strncasecmp(s, "AM", 2) && strncasecmp(s, "PM", 2)) return NULL;
			g->pm = tolower((unsigned char)*s) == 'p' ? 2 : 1;
			s += 2;
			break;
		// these are read, but say nothing of the rest
		case 'g': case 'U': case 'V': case 'W': if (!num(&s, 2, 0, *f == 'g' ? 99 : 53, *f == 'g', &v)) return NULL; break;
		case 'G': if (!num(&s, w ? w : 4, -2147481748ll, 2147483647, 1, &v)) return NULL; break;
		case 's': {
			time_t at;
			if (!num(&s, 18, -99999999999999ll, 99999999999999ll, 1, &v)) return NULL;
			at = v;
			if (!gmtime_r(&at, t)) return NULL;
			g->yy = g->pm = g->hour12 = 0;
			g->got |= 255;
			break;
		}
		case 'z':
			s = blanks(s);
			if (*s == 'Z') { s++; break; }
			if (*s != '+' && *s != '-') return NULL;
			for (int i = 0; i < 4; i++) {
				if (i == 2 && s[1] == ':') s++;
				if (!isdigit((unsigned char)*++s)) return NULL;
			}
			s++;
			break;
		case 'Z':
			if (!strncasecmp(s, "UTC", 3) || !strncasecmp(s, "GMT", 3)) { s += 3; t->tm_isdst = 0; }
			else if (loose && isalpha((unsigned char)*s)) return NULL;
			else while (isalpha((unsigned char)*s)) s++;
			break;
		default: return NULL;
		}
		if (to) *to = v;
		if (sub && !(s = parse(s, sub, t, g, loose))) return NULL;
	}
	return s;
}
// Puts together what came in parts: a century & year, an hour & which half of the day
static void join(struct tm *t, Got *g) {
	if (g->yy) {
		int y = g->yy & 0xff;
		t->tm_year = g->yy & 0x100 ? g->cent * 100 + y - 1900 : y < 69 ? y + 100 : y;
	}
	if (g->hour12 && g->pm) t->tm_hour = t->tm_hour % 12 + (g->pm - 1) * 12;
}
// The day of the week & year, from the date
static void fill(struct tm *t, int got) {
	struct tm d = { .tm_year = t->tm_year, .tm_mon = t->tm_mon, .tm_mday = t->tm_mday, .tm_hour = 12 };
	mktime(&d);
	if (!(got & WDAY)) t->tm_wday = d.tm_wday;
	if (!(got & YDAY)) t->tm_yday = d.tm_yday;
}
char *strptime(const char *restrict s, const char *restrict f, struct tm *restrict t) {
	Got g = { 0 };
	s = parse(s, f, t, &g, 0);
	if (!s) return NULL;
	join(t, &g);
	if ((g.got & (YEAR | MON | MDAY)) == (YEAR | MON | MDAY)) fill(t, g.got);
	return (char *)s;
}

int getdate_err;
struct tm *getdate(const char *s) {
	static struct tm t;
	const char *path = getenv("DATEMSK");
	struct stat st;
	char *line = NULL;
	size_t cap = 0;
	Got g;
	int hit = 0;
	time_t now = time(NULL);
	if (!path || !*path) { getdate_err = 1; return NULL; }
	FILE *f = fopen(path, "re");
	if (!f) { getdate_err = 2; return NULL; }
	getdate_err = fstat(fileno(f), &st) ? 3 : S_ISREG(st.st_mode) ? 0 : 4;
	if (getdate_err) { fclose(f); return NULL; }
	errno = 0;
	while (!hit && getline(&line, &cap, f) > 0) {
		const char *e;
		if (!*blanks(line)) continue;
		g = (Got){ 0 };
		gmtime_r(&now, &t);
		hit = (e = parse(s, line, &t, &g, 1)) && !*blanks(e);
	}
	if (!hit) getdate_err = errno == ENOMEM ? 6 : ferror(f) ? 5 : 7;
	free(line);
	fclose(f);
	if (!hit) return NULL;

	struct tm n = *gmtime(&now);
	int got = g.got;
	join(&t, &g);
	// what's left out of a time is 0, but with no time at all it's the time now
	if (got & (HOUR | MIN | SEC)) {
		if (!(got & SEC)) t.tm_sec = 0;
		if (!(got & MIN)) t.tm_min = 0;
	}
	int month = t.tm_mon, day = t.tm_mday, any = 0;
	if (got & YDAY && !(got & (MON | MDAY))) { t.tm_mon = 0; month = -1; t.tm_mday = day = t.tm_yday + 1; }
	else if (got & (MON | YEAR | MDAY)) {
		if (got & MON && !(got & YEAR) && t.tm_mon < n.tm_mon) t.tm_year++;
		if (!(got & MDAY)) t.tm_mday = day = 1, any = got & WDAY;
	} else if (got & WDAY) t.tm_mday += (t.tm_wday - n.tm_wday + 7) % 7, day = -1;
	else if (got & HOUR && t.tm_hour < n.tm_hour) t.tm_mday++, day = -1;
	int wday = t.tm_wday;
	t.tm_isdst = 0;
	time_t v = mktime(&t);
	// the first such weekday in the month
	if (any) {
		t.tm_mday += (wday - t.tm_wday + 7) % 7;
		v = mktime(&t);
	} else if (day >= 0 && ((month >= 0 && (t.tm_mday != day || t.tm_mon != month)) || (got & WDAY && t.tm_wday != wday))) v = -1, errno = EINVAL;
	if (v == -1 && errno) { getdate_err = 8; return NULL; }
	return &t;
}
