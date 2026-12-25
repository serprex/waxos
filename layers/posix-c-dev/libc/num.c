// Text to numbers & doubles to digits, both exact
#include "wax.h"
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <limits.h>
#include <math.h>
#include <inttypes.h>

int __digits(double v, int nd, int fix, char *buf, int *point) {
	enum { BIG = 1000000000, N = 170, MID = 40 };
	unsigned a[N];        // 9 digits each, the point is after a[MID - 1]
	if (v == 0) {
		*point = 1;
		int n = fix ? nd + 1 : nd;
		if (n > DIGITS) n = DIGITS;
		memset(buf, '0', n);
		return n;
	}
	unsigned long long b = bitsof(v) & 0xfffffffffffffull;
	int e = bitsof(v) >> 52 & 2047;
	if (e) b |= 1ull << 52; else e = 1;
	e -= 1075;
	int lo = MID, hi = MID; // what's used is lo to hi
	for (; b; b /= BIG) a[--lo] = b % BIG;
	while (e > 0) {
		int s = e > 29 ? 29 : e;
		unsigned c = 0;
		for (int i = MID - 1; i >= lo; i--) {
			unsigned long long x = ((unsigned long long)a[i] << s) + c;
			a[i] = x % BIG;
			c = x / BIG;
		}
		if (c) a[--lo] = c;
		e -= s;
	}
	while (e < 0) {
		int s = e < -9 ? 9 : -e;
		unsigned c = 0;
		for (int i = lo; i < hi; i++) {
			unsigned r = a[i] & ((1u << s) - 1);
			a[i] = (a[i] >> s) + c;
			c = (BIG >> s) * r;
		}
		if (c) a[hi++] = c;
		if (lo < hi && !a[lo]) lo++;
		e += s;
	}
	int n = 0;
	for (int i = lo; i < hi; i++) {
		unsigned x = a[i];
		for (int j = 8; j >= 0; j--) { buf[n + j] = '0' + x % 10; x /= 10; }
		n += 9;
	}
	int z = 0;
	while (buf[z] == '0') z++;
	n -= z;
	memmove(buf, buf + z, n);
	int p = (MID - lo) * 9 - z;
	int want = fix ? p + nd : nd;
	if (want < 0) { *point = -nd + 1; buf[0] = '0'; return 1; }
	if (want < n) {
		int up = buf[want] > '5';
		if (buf[want] == '5') {
			for (int i = want + 1; i < n; i++) if (buf[i] != '0') up = 1;
			if (!up && want) up = buf[want - 1] & 1;
		}
		n = want;
		if (up) {
			int i = n - 1;
			for (; i >= 0 && buf[i] == '9'; i--) buf[i] = '0';
			if (i >= 0) buf[i]++;
			else {
				memmove(buf + 1, buf, n);
				buf[0] = '1';
				p++;
				if (fix) n++;
				if (!n) n = 1;
			}
		}
		if (!n) { buf[0] = '0'; n = 1; p = -nd + 1; }
	} else {
		if (want > DIGITS) want = DIGITS;
		if (want > n) memset(buf + n, '0', want - n);
		n = want;
	}
	*point = p;
	return n;
}

// Whole numbers of up to 200 words, the lowest first
typedef struct { int n; unsigned w[200]; } Big;

static void mul(Big *b, unsigned m, unsigned c) {
	for (int i = 0; i < b->n; i++) {
		unsigned long long x = (unsigned long long)b->w[i] * m + c;
		b->w[i] = x;
		c = x >> 32;
	}
	if (c) b->w[b->n++] = c;
}
static void mul10(Big *b, int n) {
	for (; n >= 9; n -= 9) mul(b, 1000000000, 0);
	for (; n; n--) mul(b, 10, 0);
}
static int bits(Big *b) { return b->n ? b->n * 32 - __asm__(int, "i32.clz", b->w[b->n - 1]) : 0; }
static void shl(Big *b, int s) {
	int w = s >> 5, r = s & 31;
	if (!b->n) return;
	b->w[b->n] = 0;
	for (int i = b->n; i >= 0; i--) b->w[i + w] = b->w[i] << r | (r && i ? b->w[i - 1] >> (32 - r) : 0);
	for (int i = 0; i < w; i++) b->w[i] = 0;
	b->n += w + 1;
	while (b->n && !b->w[b->n - 1]) b->n--;
}
static int cmp(Big *a, Big *b) {
	if (a->n != b->n) return a->n - b->n;
	for (int i = a->n - 1; i >= 0; i--)
		if (a->w[i] != b->w[i]) return a->w[i] > b->w[i] ? 1 : -1;
	return 0;
}
static void sub(Big *a, Big *b) {
	unsigned c = 0;
	for (int i = 0; i < a->n; i++) {
		unsigned long long x = (unsigned long long)a->w[i] - (i < b->n ? b->w[i] : 0) - c;
		a->w[i] = x;
		c = x >> 63;
	}
	while (a->n && !a->w[a->n - 1]) a->n--;
}

// m * 2^e, where more is set if a bit was lost below m. m has its top bit set
static double make(unsigned long long m, int more, int e, int flt) {
	int p = flt ? 24 : 53, min = flt ? -149 : -1074, max = flt ? 128 : 1024;
	int cut = 64 - p;
	if (e + cut < min) cut = min - e;
	unsigned long long r;
	if (cut > 64) r = 0;
	else {
		unsigned long long half = 1ull << (cut - 1), low = cut == 64 ? m : m & ((half << 1) - 1);
		r = cut == 64 ? 0 : m >> cut;
		if (low > half || (low == half && (more || r & 1))) r++;
	}
	if (r && e + cut + (64 - __asm__(int, "i64.clz i32.wrap_i64", r)) > max) { errno = ERANGE; return __builtin_inf(); }
	if (r < 1ull << (p - 1)) errno = ERANGE;
	return scalbn((double)r, e + cut);
}

typedef struct { int (*next)(void *); void *p; int left, read; } Src;
static int rd(Src *s) {
	if (s->left <= 0) { s->read++; return -1; }
	s->left--;
	s->read++;
	return s->next(s->p);
}

double __readnum(int (*next)(void *), void *p, int max, int flt, int *took, int *read) {
	Big a, b;
	Src s = { next, p, max, 0 };
	int c = rd(&s), neg = 0;
	*took = 0;
	if (c == '-' || c == '+') { neg = c == '-'; c = rd(&s); }
	double v = 0;
	if ((c | 32) == 'i' || (c | 32) == 'n') {
		const char *w = (c | 32) == 'i' ? "infinity" : "nan";
		int i = 0;
		while (w[i] && (c | 32) == w[i]) {
			i++;
			c = rd(&s);
			if (i == 3) *took = s.read - 1;
		}
		if (i == 8) *took = s.read - 1;
		if (*w == 'n' && i == 3 && c == '(') {
			do c = rd(&s); while (isalnum(c) || c == '_');
			if (c == ')') { *took = s.read; rd(&s); }
		}
		*read = s.read;
		if (i < 3) return 0;
		v = *w == 'i' ? __builtin_inf() : __builtin_nan();
		return neg ? -v : v;
	}
	int hex = 0, any = 0, dot = 0, exp = 0, n = 0, more = 0;
	unsigned long long m = 0;
	a.n = 0;
	if (c == '0') {
		any = 1;
		*took = s.read;
		c = rd(&s);
		if ((c | 32) == 'x') { hex = 1; any = 0; c = rd(&s); }
	}
	for (;; c = rd(&s)) {
		if (c == '.' && !dot) { dot = 1; if (any) *took = s.read; continue; }
		if (!(hex ? isxdigit(c) : isdigit(c))) break;
		any = 1;
		*took = s.read;
		int d = isdigit(c) ? c - '0' : (c | 32) - 'a' + 10;
		if (hex) {
			if (m >> 60) { more |= d; if (!dot) exp += 4; }
			else { m = m << 4 | d; if (dot) exp -= 4; }
		} else {
			if (!n && !d) { if (dot) exp--; continue; }
			// past 800 digits only whether there's something counts
			if (n < 800) {
				n++;
				if (n <= 19) m = m * 10 + d;
				else {
					if (n == 20) { a.n = 2; a.w[0] = m; a.w[1] = m >> 32; }
					mul(&a, 10, d);
				}
				if (dot) exp--;
			} else { more |= d; if (!dot) exp++; }
		}
	}
	if (any && (c | 32) == (hex ? 'p' : 'e')) {
		int en = 0, x = 0;
		c = rd(&s);
		if (c == '-' || c == '+') { en = c == '-'; c = rd(&s); }
		if (isdigit(c)) {
			for (; isdigit(c); c = rd(&s)) {
				if (x < 100000) x = x * 10 + c - '0';
				*took = s.read;
			}
			exp += en ? -x : x;
		}
	}
	*read = s.read;
	if (!m) return neg ? -0.0 : 0;
	if (hex) {
		int z = __asm__(int, "i64.clz i32.wrap_i64", m);
		v = make(m << z, more, exp - z, flt);
	} else if (n <= 15 && exp >= -22 && exp <= 22 && !flt) {
		// both are exact, so there's one rounding
		static const double p10[] = { 1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22 };
		v = exp < 0 ? m / p10[-exp] : m * p10[exp];
	} else if (exp + n > 400) { errno = ERANGE; v = __builtin_inf(); }
	else if (exp + n < -400) { errno = ERANGE; v = 0; }
	else {
		if (n <= 19) { a.n = m >> 32 ? 2 : 1; a.w[0] = m; a.w[1] = m >> 32; }
		b.n = 1;
		b.w[0] = 1;
		if (exp > 0) mul10(&a, exp); else mul10(&b, -exp);
		// a / b has 64 or 65 bits once a is shifted by s
		int sh = 64 - bits(&a) + bits(&b);
		if (sh > 0) shl(&a, sh); else shl(&b, -sh);
		unsigned long long q = 0;
		int top = 0;
		shl(&b, 64);
		for (int i = 64; i >= 0; i--) {
			if (i < 64) shl(&a, 1);
			int in = cmp(&a, &b) >= 0;
			if (in) sub(&a, &b);
			if (i == 64) top = in;
			else q = q << 1 | in;
		}
		if (top) { more |= q & 1; q = q >> 1 | 1ull << 63; sh--; }
		v = make(q, more || a.n, -sh, flt);
	}
	return neg ? -v : v;
}

static int nextc(void *p) {
	const char **s = p;
	// stays at the end
	return **s ? (unsigned char)*(*s)++ : -1;
}
static double parse(const char *s, char **end, int flt) {
	const char *p = s;
	while (isspace((unsigned char)*p)) p++;
	const char *q = p;
	int took, read;
	double v = __readnum(nextc, &q, 0x7fffffff, flt, &took, &read);
	if (end) *end = (char *)(took ? p + took : s);
	return v;
}
double strtod(const char *restrict s, char **restrict e) { return parse(s, e, 0); }
float strtof(const char *restrict s, char **restrict e) { return parse(s, e, 1); }
long double strtold(const char *restrict s, char **restrict e) { return parse(s, e, 0); }
double atof(const char *s) { return strtod(s, NULL); }

// max is the largest value, min how far below 0 it goes
static unsigned long long whole(const char *s, char **end, int base, unsigned long long max, unsigned long long min) {
	const char *p = s;
	int neg = 0, any = 0, over = 0;
	unsigned long long v = 0;
	if (end) *end = (char *)s;
	if (base < 0 || base == 1 || base > 36) { errno = EINVAL; return 0; }
	while (isspace((unsigned char)*p)) p++;
	if (*p == '-' || *p == '+') neg = *p++ == '-';
	if ((base == 0 || base == 16) && *p == '0' && (p[1] | 32) == 'x' && isxdigit((unsigned char)p[2])) { p += 2; base = 16; }
	if (!base) base = *p == '0' ? 8 : 10;
	unsigned long long lim = neg ? min : max;
	for (;; p++) {
		int d = isdigit((unsigned char)*p) ? *p - '0' : isalpha((unsigned char)*p) ? (*p | 32) - 'a' + 10 : 99;
		if (d >= base) break;
		any = 1;
		if (over || v > (lim - d) / base || (unsigned)d > lim) over = 1;
		else v = v * base + d;
	}
	if (end && any) *end = (char *)p;
	if (over) { errno = ERANGE; return min == max ? max : neg ? -min : max; }
	return neg ? -v : v;
}
long long strtoll(const char *restrict s, char **restrict e, int b) { return whole(s, e, b, LLONG_MAX, 1ull << 63); }
unsigned long long strtoull(const char *restrict s, char **restrict e, int b) { return whole(s, e, b, ULLONG_MAX, ULLONG_MAX); }
long strtol(const char *restrict s, char **restrict e, int b) { return whole(s, e, b, LONG_MAX, 1ull << 31); }
unsigned long strtoul(const char *restrict s, char **restrict e, int b) { return whole(s, e, b, ULONG_MAX, ULONG_MAX); }
intmax_t strtoimax(const char *restrict s, char **restrict e, int b) { return strtoll(s, e, b); }
uintmax_t strtoumax(const char *restrict s, char **restrict e, int b) { return strtoull(s, e, b); }
int atoi(const char *s) { return strtol(s, NULL, 10); }
long atol(const char *s) { return strtol(s, NULL, 10); }
long long atoll(const char *s) { return strtoll(s, NULL, 10); }
