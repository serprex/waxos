// Locales. C & C.UTF-8 differ only in LC_CTYPE, so it's the only one kept. The others are always C
#include "wax.h"
#include <ctype.h>
#include <langinfo.h>
#include <libintl.h>
#include <locale.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <wchar.h>
#include <wctype.h>

static struct __locale c = { 1 }, utf8 = { 4 };
static int global = 1;       // __mbmax of what setlocale set. uselocale's can hide it
static locale_t mine = LC_GLOBAL_LOCALE;

static int maxof(locale_t l) { return l == LC_GLOBAL_LOCALE ? global : l->mbmax; }

// How long l's characters can be, or 0 if there's no such locale. "" is what the environment has for category c
static int mbmax(int c, const char *l) {
	static const char vars[][12] = { "LC_ALL", "LC_COLLATE", "LC_CTYPE", "LC_MESSAGES", "LC_MONETARY", "LC_NUMERIC", "LC_TIME", "LANG" };
	if (!*l && (!(l = getenv(vars[0])) || !*l) && (!(l = getenv(vars[c])) || !*l) && (!(l = getenv(vars[7])) || !*l)) l = "C";
	return !strcmp(l, "C") || !strcmp(l, "POSIX") ? 1 : !strcmp(l, "C.UTF-8") ? 4 : 0;
}
char *setlocale(int c, const char *l) {
	if (c < 0 || c > LC_TIME) return NULL;
	if (l) {
		// all or none are set
		for (int i = c ? c : 1; i <= (c ? c : LC_TIME); i++) if (!mbmax(i, l)) return NULL;
		if (!c || c == LC_CTYPE) {
			global = mbmax(LC_CTYPE, l);
			__mbmax = maxof(mine);
		}
	}
	return (!c || c == LC_CTYPE) && global > 1 ? "C.UTF-8" : "C";
}
struct lconv *localeconv(void) {
	static struct lconv l = {
		".", "", "", "", "", "", "", "", "", "", 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127
	};
	return &l;
}

// There are only two to have, so nothing is made or freed
locale_t newlocale(int m, const char *l, locale_t base) {
	if (!l || m & ~LC_ALL_MASK) { errno = EINVAL; return (locale_t)0; }
	for (int i = 1; i <= LC_TIME; i++) if (m >> i & 1 && !mbmax(i, l)) { errno = ENOENT; return (locale_t)0; }
	return m & LC_CTYPE_MASK ? mbmax(LC_CTYPE, l) > 1 ? &utf8 : &c : base ? base : &c;
}
locale_t duplocale(locale_t l) { return maxof(l) > 1 ? &utf8 : &c; }
void freelocale(locale_t l) { (void)l; }
locale_t uselocale(locale_t l) {
	locale_t was = mine;
	if (l) {
		mine = l;
		__mbmax = maxof(l);
	}
	return was;
}
const char *getlocalename_l(int c, locale_t l) {
	if (c <= 0 || c > LC_TIME) return NULL;
	return c == LC_CTYPE && maxof(l) > 1 ? "C.UTF-8" : "C";
}

char *nl_langinfo_l(nl_item i, locale_t l) { return i == CODESET ? maxof(l) > 1 ? "UTF-8" : "ASCII" : nl_langinfo(i); }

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

char *gettext_l(const char *s, locale_t l) { (void)l; return gettext(s); }
char *dgettext_l(const char *d, const char *s, locale_t l) { (void)l; return dgettext(d, s); }
char *dcgettext_l(const char *d, const char *s, int c, locale_t l) { (void)l; return dcgettext(d, s, c); }
char *ngettext_l(const char *a, const char *b, unsigned long n, locale_t l) { (void)l; return ngettext(a, b, n); }
char *dngettext_l(const char *d, const char *a, const char *b, unsigned long n, locale_t l) { (void)l; return dngettext(d, a, b, n); }
char *dcngettext_l(const char *d, const char *a, const char *b, unsigned long n, int c, locale_t l) { (void)l; return dcngettext(d, a, b, n, c); }
