// Locales. C & C.UTF-8 differ only in LC_CTYPE, & in that messages are only translated in C.UTF-8
#include "wax.h"
#include <ctype.h>
#include <langinfo.h>
#include <locale.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <wchar.h>
#include <wctype.h>

static struct __locale made[LC_ALL_MASK + 1]; // each there can be, by its bits
static int global;           // the bits of what setlocale set. uselocale's can hide it
static _Thread_local locale_t mine = LC_GLOBAL_LOCALE;

static int bits(locale_t l) { return l == LC_GLOBAL_LOCALE ? global : l->utf8; }
static int maxof(int b) { return b & LC_CTYPE_MASK ? 4 : 1; }
int __isutf8(int c, locale_t l) { return bits(l ? l : mine) >> c & 1; }
static locale_t get(int b) { made[b].utf8 = b; return &made[b]; }

// 1 if l is C.UTF-8, 0 for C, or -1 if there's no such locale. "" is what the environment has for category c
static int isutf8(int c, const char *l) {
	static const char vars[][12] = { "LC_ALL", "LC_COLLATE", "LC_CTYPE", "LC_MESSAGES", "LC_MONETARY", "LC_NUMERIC", "LC_TIME", "LANG" };
	if (!*l && (!(l = getenv(vars[0])) || !*l) && (!(l = getenv(vars[c])) || !*l) && (!(l = getenv(vars[7])) || !*l)) l = "C";
	return !strcmp(l, "C") || !strcmp(l, "POSIX") ? 0 : !strcmp(l, "C.UTF-8") ? 1 : -1;
}
// b with the categories in mask set to l, or -1
static int with(int b, int mask, const char *l) {
	for (int i = 1; i <= LC_TIME; i++) if (mask >> i & 1) {
		int u = isutf8(i, l);
		if (u < 0) return -1;
		b = (b & ~(1 << i)) | u << i;
	}
	return b;
}
char *setlocale(int c, const char *l) {
	if (c < 0 || c > LC_TIME) return NULL;
	// When categories differ LC_ALL is C/ & a 0 or 1 for each, which can be given back
	static char mixed[] = "C/000000";
	if (l) {
		int b = 0;
		if (!c && !strncmp(l, "C/", 2) && strlen(l) == sizeof mixed - 1) {
			for (int i = 1; i <= LC_TIME; i++) {
				if (l[i + 1] != '0' && l[i + 1] != '1') return NULL;
				b |= (l[i + 1] - '0') << i;
			}
		} else b = with(global, c ? 1 << c : LC_ALL_MASK, l);
		if (b < 0) return NULL;
		global = b;
		__mbglobal = maxof(global);
	}
	if (c) return global >> c & 1 ? "C.UTF-8" : "C";
	if (!global || global == LC_ALL_MASK) return global ? "C.UTF-8" : "C";
	for (int i = 1; i <= LC_TIME; i++) mixed[i + 1] = '0' + (global >> i & 1);
	return mixed;
}
struct lconv *localeconv(void) {
	static struct lconv l = {
		".", "", "", "", "", "", "", "", "", "", 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127
	};
	return &l;
}

// There are few to have, so none are freed
locale_t newlocale(int m, const char *l, locale_t base) {
	if (!l || m & ~LC_ALL_MASK) { errno = EINVAL; return (locale_t)0; }
	int b = with(base ? bits(base) : 0, m, l);
	if (b < 0) { errno = ENOENT; return (locale_t)0; }
	return get(b);
}
locale_t duplocale(locale_t l) { return get(bits(l)); }
void freelocale(locale_t l) { (void)l; }
locale_t uselocale(locale_t l) {
	locale_t was = mine;
	if (l) {
		mine = l;
		__mbmine = l == LC_GLOBAL_LOCALE ? 0 : maxof(l->utf8);
	}
	return was;
}
const char *getlocalename_l(int c, locale_t l) {
	if (c <= 0 || c > LC_TIME) return NULL;
	return bits(l) >> c & 1 ? "C.UTF-8" : "C";
}

char *nl_langinfo_l(nl_item i, locale_t l) { return i == CODESET ? maxof(bits(l)) > 1 ? "UTF-8" : "ASCII" : nl_langinfo(i); }

// All the rest are the same in both
#define C1(f) int f##_l(int c, locale_t l) { (void)l; return f(c); }
C1(isalnum) C1(isalpha) C1(isblank) C1(iscntrl) C1(isdigit) C1(isgraph) C1(islower)
C1(isprint) C1(ispunct) C1(isspace) C1(isupper) C1(isxdigit) C1(tolower) C1(toupper)
#define W1(f) int f##_l(wint_t c, locale_t l) { (void)l; return f(c); }
W1(iswalnum) W1(iswalpha) W1(iswblank) W1(iswcntrl) W1(iswdigit) W1(iswgraph) W1(iswlower)
W1(iswprint) W1(iswpunct) W1(iswspace) W1(iswupper) W1(iswxdigit)
wint_t towlower_l(wint_t c, locale_t l) { (void)l; return towlower(c); }
wint_t towupper_l(wint_t c, locale_t l) { (void)l; return towupper(c); }
wint_t towctrans_l(wint_t c, wctrans_t t, locale_t l) { (void)l; return towctrans(c, t); }
wctrans_t wctrans_l(const char *s, locale_t l) { (void)l; return wctrans(s); }
wctype_t wctype_l(const char *s, locale_t l) { (void)l; return wctype(s); }
int iswctype_l(wint_t c, wctype_t t, locale_t l) { (void)l; return iswctype(c, t); }

int strcoll_l(const char *a, const char *b, locale_t l) { (void)l; return strcoll(a, b); }
size_t strxfrm_l(char *restrict a, const char *restrict b, size_t n, locale_t l) { (void)l; return strxfrm(a, b, n); }
char *strerror_l(int e, locale_t l) { (void)l; return strerror(e); }
int strcasecmp_l(const char *a, const char *b, locale_t l) { (void)l; return strcasecmp(a, b); }
int strncasecmp_l(const char *a, const char *b, size_t n, locale_t l) { (void)l; return strncasecmp(a, b, n); }
int wcscoll_l(const wchar_t *a, const wchar_t *b, locale_t l) { (void)l; return wcscoll(a, b); }
size_t wcsxfrm_l(wchar_t *restrict a, const wchar_t *restrict b, size_t n, locale_t l) { (void)l; return wcsxfrm(a, b, n); }
int wcscasecmp_l(const wchar_t *a, const wchar_t *b, locale_t l) { (void)l; return wcscasecmp(a, b); }
int wcsncasecmp_l(const wchar_t *a, const wchar_t *b, size_t n, locale_t l) { (void)l; return wcsncasecmp(a, b, n); }
size_t strftime_l(char *restrict s, size_t n, const char *restrict f, const struct tm *restrict t, locale_t l) { (void)l; return strftime(s, n, f, t); }

