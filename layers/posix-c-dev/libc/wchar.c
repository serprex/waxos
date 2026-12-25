// Wide characters. Text outside is bytes in C & UTF-8 in C.UTF-8
#define _XOPEN_SOURCE 800 // for wcwidth
#include "wax.h"
#include <wchar.h>
#include <uchar.h>
#include <wctype.h>
#include <stdlib.h>
#include <string.h>
#include <inttypes.h>
#include <time.h>

size_t __getutf8(wchar_t *w, const char *s, size_t n, void *state) {
	mbstate_t *st = state;
	for (size_t i = 0; i < n; i++) {
		unsigned c = (unsigned char)s[i];
		if (!st->need) {
			if (c < 0x80) { if (w) *w = c; return c ? i + 1 : 0; }
			if (c < 0xc2 || c > 0xf4) goto bad;
			// got has the bits so far, & in the top 2 bits how long it is
			int k = c < 0xe0 ? 1 : c < 0xf0 ? 2 : 3;
			st->need = k;
			st->got = (c & (0x3f >> k)) | (unsigned)k << 30;
			continue;
		}
		if ((c & 0xc0) != 0x80) goto bad;
		unsigned v = (st->got & 0x3fffffff) << 6 | (c & 63), k = st->got >> 30;
		// too long, a surrogate, or too large
		if (st->need == k && ((k == 2 && (v < 0x20 || v - 0x360 < 0x20)) || (k == 3 && (v < 0x10 || v > 0x10f)))) goto bad;
		st->got = v | k << 30;
		if (!--st->need) {
			if (w) *w = v;
			return i + 1;
		}
	}
	return (size_t)-2;
bad:
	st->need = 0;
	errno = EILSEQ;
	return (size_t)-1;
}
size_t mbrtowc(wchar_t *restrict w, const char *restrict s, size_t n, mbstate_t *restrict st) {
	static mbstate_t own;
	if (!s) { s = ""; n = 1; w = NULL; }
	if (__mbmax() > 1) return __getutf8(w, s, n, st ? st : &own);
	if (!n) return (size_t)-2;
	unsigned c = (unsigned char)*s;
	if (w) *w = WIDE(c);
	return c != 0;
}
size_t wcrtomb(char *restrict s, wchar_t w, mbstate_t *restrict st) {
	(void)st;
	return s ? (size_t)__putwc(s, w) : 1;
}
int mbsinit(const mbstate_t *s) { return !s || !s->need; }
size_t mbrlen(const char *restrict s, size_t n, mbstate_t *restrict st) { static mbstate_t own; return mbrtowc(NULL, s, n, st ? st : &own); }
// Reads at most len bytes of *s. One cut off there is kept in st, & gives no error
size_t mbsnrtowcs(wchar_t *restrict w, const char **restrict s, size_t len, size_t n, mbstate_t *restrict st) {
	static mbstate_t own;
	const char *p = *s;
	size_t max = strnlen(p, len);
	// with its 0, if that's in there
	const char *end = p + max + (max < len);
	mbstate_t t = st ? *st : own;
	size_t i = 0;
	for (; (!w || i < n) && p < end; i++) {
		wchar_t c;
		size_t k = mbrtowc(&c, p, end - p, &t);
		if (k == (size_t)-1) { if (w) *s = p; return -1; }
		if (k == (size_t)-2) { p = end; break; }
		if (w) w[i] = c;
		if (!c) { p = NULL; break; }
		p += k;
	}
	if (w) {
		*s = p;
		if (st) *st = t; else own = t;
	}
	return i;
}
size_t mbsrtowcs(wchar_t *restrict w, const char **restrict s, size_t n, mbstate_t *restrict st) {
	const char *p = *s;
	mbstate_t t = {0};
	size_t i = 0;
	if (st) t = *st;
	for (; !w || i < n; i++) {
		wchar_t c;
		size_t k = mbrtowc(&c, p, 4, &t);
		if (k >= (size_t)-2) { errno = EILSEQ; if (w) *s = p; return -1; }
		if (w) w[i] = c;
		if (!c) { p = NULL; break; }
		p += k;
	}
	if (w) *s = p;
	return i;
}
size_t wcsnrtombs(char *restrict d, const wchar_t **restrict s, size_t len, size_t n, mbstate_t *restrict st) {
	const wchar_t *p = *s;
	size_t i = 0;
	(void)st;
	for (; len; p++, len--) {
		char b[4];
		int k = __putwc(b, *p);
		if (k < 0) { if (d) *s = p; return -1; }
		if (d && i + k > n) break;
		if (d) memcpy(d + i, b, k);
		if (!*p) { p = NULL; break; }
		i += k;
	}
	if (d) *s = p;
	return i;
}
size_t wcsrtombs(char *restrict d, const wchar_t **restrict s, size_t n, mbstate_t *restrict st) { return wcsnrtombs(d, s, -1, n, st); }
int mbtowc(wchar_t *restrict w, const char *restrict s, size_t n) {
	mbstate_t t = {0};
	if (!s) return 0;
	size_t k = mbrtowc(w, s, n, &t);
	if (k == (size_t)-2) errno = EILSEQ;
	return k >= (size_t)-2 ? -1 : (int)k;
}
int mblen(const char *s, size_t n) { return mbtowc(NULL, s, n); }
int wctomb(char *s, wchar_t w) { return s ? __putwc(s, w) : 0; }
size_t mbstowcs(wchar_t *restrict w, const char *restrict s, size_t n) { return mbsrtowcs(w, &s, n, NULL); }
size_t wcstombs(char *restrict d, const wchar_t *restrict s, size_t n) { return wcsrtombs(d, &s, n, NULL); }
wint_t btowc(int c) { return c >= 0 && c < (__mbmax() > 1 ? 128 : 256) ? (wint_t)WIDE(c) : WEOF; }
int wctob(wint_t c) { return c < 128 ? (int)c : __mbmax() == 1 && c == WIDE(c & 255) ? (int)(c & 255) : EOF; }

size_t mbrtoc32(char32_t *restrict w, const char *restrict s, size_t n, mbstate_t *restrict st) { static mbstate_t own; return mbrtowc((wchar_t *)w, s, n, st ? st : &own); }
size_t c32rtomb(char *restrict s, char32_t w, mbstate_t *restrict st) { return wcrtomb(s, w, st); }
size_t mbrtoc16(char16_t *restrict w, const char *restrict s, size_t n, mbstate_t *restrict st) {
	static mbstate_t own;
	if (!st) st = &own;
	// need 4 marks the second half of a pair, kept in got
	if (st->need == 4) {
		if (w) *w = st->got;
		st->need = 0;
		return (size_t)-3;
	}
	wchar_t c = 0;
	size_t k = mbrtowc(&c, s, n, st);
	if (k >= (size_t)-3) return k;
	if (c > 0xffff) {
		st->need = 4;
		st->got = 0xdc00 + (c & 0x3ff);
		c = 0xd7c0 + (c >> 10);
	}
	if (w && s) *w = c;
	return k;
}
size_t c16rtomb(char *restrict s, char16_t w, mbstate_t *restrict st) {
	static mbstate_t own;
	if (!st) st = &own;
	if (!s) { st->need = 0; return 1; }
	if (st->need) {
		st->need = 0;
		if (w >> 10 != 0x37) { errno = EILSEQ; return -1; }
		return __putwc(s, 0x10000 + ((st->got & 0x3ff) << 10) + (w & 0x3ff));
	}
	if (w >> 10 == 0x36) { st->need = 4; st->got = w; return 0; }
	return __putwc(s, w);
}

static wint_t get(FILE *f) {
	mbstate_t t = {0};
	wchar_t w;
	for (;;) {
		int c = getc_unlocked(f);
		if (c < 0) { if (t.need) errno = EILSEQ; return WEOF; }
		char b = c;
		size_t k = mbrtowc(&w, &b, 1, &t);
		if (k == (size_t)-1) return WEOF;
		if (k != (size_t)-2) return w;
	}
}
wint_t fgetwc(FILE *f) {
	TAKE((Lock *)f);
	wint_t w = get(f);
	GIVE((Lock *)f);
	return w;
}
wint_t fputwc(wchar_t w, FILE *f) {
	char b[4];
	int n = __putwc(b, w);
	return n < 0 || fwrite(b, 1, n, f) != (size_t)n ? WEOF : (wint_t)w;
}
wint_t ungetwc(wint_t w, FILE *f) {
	char b[4];
	if (w == WEOF) return WEOF;
	TAKE((Lock *)f);
	for (int n = __putwc(b, w); n > 0;) if (ungetc((unsigned char)b[--n], f) < 0) { w = WEOF; break; }
	GIVE((Lock *)f);
	return w;
}
wint_t getwc(FILE *f) { return fgetwc(f); }
wint_t getwchar(void) { return fgetwc(stdin); }
wint_t putwc(wchar_t w, FILE *f) { return fputwc(w, f); }
wint_t putwchar(wchar_t w) { return fputwc(w, stdout); }
wchar_t *fgetws(wchar_t *restrict s, int n, FILE *restrict f) {
	int i = 0, bad = 0;
	TAKE((Lock *)f);
	while (i < n - 1) {
		wint_t c = get(f);
		if (c == WEOF) { bad = !i || ferror(f); break; }
		s[i++] = c;
		if (c == '\n') break;
	}
	GIVE((Lock *)f);
	if (bad) return NULL;
	s[i] = 0;
	return s;
}
int fputws(const wchar_t *restrict s, FILE *restrict f) {
	int r = 0;
	TAKE((Lock *)f);
	for (; !r && *s; s++) if (fputwc(*s, f) == WEOF) r = -1;
	GIVE((Lock *)f);
	return r;
}
int fwide(FILE *f, int m) { (void)f; return m; }

// s as the locale's text, from malloc
static char *narrow(const wchar_t *s) {
	const wchar_t *p = s;
	size_t n = wcsrtombs(NULL, &p, 0, NULL);
	char *b = n == (size_t)-1 ? NULL : malloc(n + 1);
	if (b) wcsrtombs(b, &s, n + 1, NULL);
	return b;
}
// printf & scanf go through the locale's text. So widths & precisions count bytes, & what the locale lacks is an error
int vfwprintf(FILE *restrict f, const wchar_t *restrict s, va_list ap) {
	char *n = narrow(s);
	int r = n ? vfprintf(f, n, ap) : -1;
	free(n);
	return r;
}
int vswprintf(wchar_t *restrict d, size_t n, const wchar_t *restrict s, va_list ap) {
	char *f = narrow(s), *b = NULL;
	int r = -1;
	if (f && vasprintf(&b, f, ap) >= 0) {
		const char *p = b;
		size_t k = mbsrtowcs(d, &p, n, NULL);
		if (k < n) r = k;
		else if (n) { if (k != (size_t)-1) d[n - 1] = 0; errno = EOVERFLOW; }
	}
	free(f);
	free(b);
	return r;
}
int vfwscanf(FILE *restrict f, const wchar_t *restrict s, va_list ap) {
	char *n = narrow(s);
	int r = n ? vfscanf(f, n, ap) : -1;
	free(n);
	return r;
}
int vswscanf(const wchar_t *restrict d, const wchar_t *restrict s, va_list ap) {
	char *n = narrow(s), *b = narrow(d);
	int r = n && b ? vsscanf(b, n, ap) : -1;
	free(n);
	free(b);
	return r;
}
int vwprintf(const wchar_t *restrict f, va_list ap) { return vfwprintf(stdout, f, ap); }
int vwscanf(const wchar_t *restrict f, va_list ap) { return vfwscanf(stdin, f, ap); }
#define VA(call) va_list ap; va_start(ap, f); int r = call; va_end(ap); return r
int fwprintf(FILE *restrict s, const wchar_t *restrict f, ...) { VA(vfwprintf(s, f, ap)); }
int wprintf(const wchar_t *restrict f, ...) { VA(vfwprintf(stdout, f, ap)); }
int swprintf(wchar_t *restrict d, size_t n, const wchar_t *restrict f, ...) { VA(vswprintf(d, n, f, ap)); }
int fwscanf(FILE *restrict s, const wchar_t *restrict f, ...) { VA(vfwscanf(s, f, ap)); }
int wscanf(const wchar_t *restrict f, ...) { VA(vfwscanf(stdin, f, ap)); }
int swscanf(const wchar_t *restrict s, const wchar_t *restrict f, ...) { VA(vswscanf(s, f, ap)); }

size_t wcslen(const wchar_t *s) { const wchar_t *p = s; while (*p) p++; return p - s; }
size_t wcsnlen(const wchar_t *s, size_t n) { size_t i = 0; while (i < n && s[i]) i++; return i; }
wchar_t *wmemcpy(wchar_t *restrict a, const wchar_t *restrict b, size_t n) { return memcpy(a, b, n * 4); }
wchar_t *wmemmove(wchar_t *a, const wchar_t *b, size_t n) { return memmove(a, b, n * 4); }
wchar_t *wmemset(wchar_t *a, wchar_t c, size_t n) { for (size_t i = 0; i < n; i++) a[i] = c; return a; }
wchar_t *wmemchr(const wchar_t *s, wchar_t c, size_t n) { for (; n; n--, s++) if (*s == c) return (wchar_t *)s; return NULL; }
int wmemcmp(const wchar_t *a, const wchar_t *b, size_t n) { for (; n && *a == *b; n--, a++, b++) ; return n ? *a < *b ? -1 : 1 : 0; }
wchar_t *wcpcpy(wchar_t *restrict a, const wchar_t *restrict b) { size_t n = wcslen(b); wmemcpy(a, b, n + 1); return a + n; }
wchar_t *wcpncpy(wchar_t *restrict a, const wchar_t *restrict b, size_t n) { size_t k = wcsnlen(b, n); wmemcpy(a, b, k); wmemset(a + k, 0, n - k); return a + k; }
wchar_t *wcscpy(wchar_t *restrict a, const wchar_t *restrict b) { return wmemcpy(a, b, wcslen(b) + 1); }
wchar_t *wcsncpy(wchar_t *restrict a, const wchar_t *restrict b, size_t n) { wcpncpy(a, b, n); return a; }
wchar_t *wcscat(wchar_t *restrict a, const wchar_t *restrict b) { wcscpy(a + wcslen(a), b); return a; }
wchar_t *wcsncat(wchar_t *restrict a, const wchar_t *restrict b, size_t n) { size_t k = wcsnlen(b, n); wchar_t *e = a + wcslen(a); wmemcpy(e, b, k); e[k] = 0; return a; }
size_t wcslcpy(wchar_t *restrict a, const wchar_t *restrict b, size_t n) {
	size_t m = wcslen(b), k = m < n ? m : n - 1;
	if (n) { wmemcpy(a, b, k); a[k] = 0; }
	return m;
}
size_t wcslcat(wchar_t *restrict a, const wchar_t *restrict b, size_t n) {
	size_t m = wcsnlen(a, n);
	return m == n ? n + wcslen(b) : m + wcslcpy(a + m, b, n - m);
}
wchar_t *wcschr(const wchar_t *s, wchar_t c) { for (;; s++) { if (*s == c) return (wchar_t *)s; if (!*s) return NULL; } }
wchar_t *wcsrchr(const wchar_t *s, wchar_t c) { const wchar_t *r = NULL; for (;; s++) { if (*s == c) r = s; if (!*s) return (wchar_t *)r; } }
size_t wcsspn(const wchar_t *s, const wchar_t *t) { size_t i = 0; while (s[i] && wcschr(t, s[i])) i++; return i; }
size_t wcscspn(const wchar_t *s, const wchar_t *t) { size_t i = 0; while (s[i] && !wcschr(t, s[i])) i++; return i; }
wchar_t *wcspbrk(const wchar_t *s, const wchar_t *t) { s += wcscspn(s, t); return *s ? (wchar_t *)s : NULL; }
int wcsncmp(const wchar_t *a, const wchar_t *b, size_t n) { for (; n && *a && *a == *b; n--, a++, b++) ; return n ? (*a > *b) - (*a < *b) : 0; }
int wcscmp(const wchar_t *a, const wchar_t *b) { return wcsncmp(a, b, (size_t)-1); }
int wcsncasecmp(const wchar_t *a, const wchar_t *b, size_t n) {
	for (; n; n--, a++, b++) {
		wint_t x = towlower(*a), y = towlower(*b);
		if (x != y) return x < y ? -1 : 1;
		if (!x) break;
	}
	return 0;
}
int wcscasecmp(const wchar_t *a, const wchar_t *b) { return wcsncasecmp(a, b, (size_t)-1); }
int wcscoll(const wchar_t *a, const wchar_t *b) { return wcscmp(a, b); }
size_t wcsxfrm(wchar_t *restrict a, const wchar_t *restrict b, size_t n) {
	size_t k = wcslen(b);
	if (k < n) wcscpy(a, b);
	return k;
}
wchar_t *wcsstr(const wchar_t *h, const wchar_t *s) {
	size_t n = wcslen(s);
	for (;; h++) { if (!wcsncmp(h, s, n)) return (wchar_t *)h; if (!*h) return NULL; }
}
wchar_t *wcstok(wchar_t *restrict s, const wchar_t *restrict t, wchar_t **restrict save) {
	if (!s) s = *save;
	if (!s) return NULL;
	s += wcsspn(s, t);
	if (!*s) { *save = NULL; return NULL; }
	wchar_t *e = s + wcscspn(s, t);
	*save = *e ? e + 1 : NULL;
	*e = 0;
	return s;
}
wchar_t *wcsdup(const wchar_t *s) { size_t n = wcslen(s) + 1; wchar_t *p = malloc(n * 4); return p ? wmemcpy(p, s, n) : NULL; }
int wcwidth(wchar_t c) {
	if (!c) return 0;
	if (!iswprint(c)) return -1;
	if ((c >= 0x300 && c < 0x370) || (c >= 0x200b && c < 0x2010) || (c >= 0xfe00 && c < 0xfe10)) return 0;
	return (c >= 0x1100 && c < 0x1160) || (c >= 0x2e80 && c < 0xa4d0) || (c >= 0xac00 && c < 0xd7a4) || (c >= 0xf900 && c < 0xfb00)
		|| (c >= 0xff00 && c < 0xff61) || (c >= 0x1f300 && c < 0x1f650) || (c >= 0x1f900 && c < 0x1fa00) || (c >= 0x20000 && c < 0x40000) ? 2 : 1;
}

int wcswidth(const wchar_t *s, size_t n) {
	int all = 0;
	for (; n && *s; n--, s++) {
		int w = wcwidth(*s);
		if (w < 0) return -1;
		all += w;
	}
	return all;
}

// Numbers have only ASCII in them, so their text is cut at the first other character
static char *ascii(const wchar_t *s, size_t *skip) {
	size_t k = 0, n = 0;
	while (iswspace(s[k])) k++;
	while (s[k + n] > 0 && s[k + n] < 128) n++;
	char *b = malloc(n + 1);
	if (b) { for (size_t i = 0; i < n; i++) b[i] = s[k + i]; b[n] = 0; }
	*skip = k;
	return b;
}
#define TONUM(type, name, call) type name { \
	size_t k; char *b = ascii(s, &k), *q; \
	if (!b) return 0; \
	type v = call; \
	if (e) *e = (wchar_t *)s + (q == b ? 0 : k + (q - b)); \
	free(b); return v; }
TONUM(double, wcstod(const wchar_t *restrict s, wchar_t **restrict e), strtod(b, &q))
TONUM(float, wcstof(const wchar_t *restrict s, wchar_t **restrict e), strtof(b, &q))
TONUM(long double, wcstold(const wchar_t *restrict s, wchar_t **restrict e), strtold(b, &q))
TONUM(long, wcstol(const wchar_t *restrict s, wchar_t **restrict e, int base), strtol(b, &q, base))
TONUM(long long, wcstoll(const wchar_t *restrict s, wchar_t **restrict e, int base), strtoll(b, &q, base))
TONUM(unsigned long, wcstoul(const wchar_t *restrict s, wchar_t **restrict e, int base), strtoul(b, &q, base))
TONUM(unsigned long long, wcstoull(const wchar_t *restrict s, wchar_t **restrict e, int base), strtoull(b, &q, base))
TONUM(intmax_t, wcstoimax(const wchar_t *restrict s, wchar_t **restrict e, int base), strtoll(b, &q, base))
TONUM(uintmax_t, wcstoumax(const wchar_t *restrict s, wchar_t **restrict e, int base), strtoull(b, &q, base))

size_t wcsftime(wchar_t *restrict d, size_t n, const wchar_t *restrict s, const struct tm *restrict t) {
	char *f = narrow(s), *b = malloc(n * 4 + 1);
	size_t r = 0;
	if (f && b && strftime(b, n * 4 + 1, f, t)) {
		const char *p = b;
		r = mbsrtowcs(d, &p, n, NULL);
		if (r >= n) r = 0;
	}
	free(f);
	free(b);
	return r;
}
