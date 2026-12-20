#include <ctype.h>
#include <wctype.h>
#include <string.h>

int isdigit(int c) { return (unsigned)c - '0' < 10; }
int isupper(int c) { return (unsigned)c - 'A' < 26; }
int islower(int c) { return (unsigned)c - 'a' < 26; }
int isalpha(int c) { return ((unsigned)c | 32) - 'a' < 26; }
int isalnum(int c) { return isalpha(c) || isdigit(c); }
int isblank(int c) { return c == ' ' || c == '\t'; }
int iscntrl(int c) { return (unsigned)c < 32 || c == 127; }
int isgraph(int c) { return (unsigned)c - 33 < 94; }
int isprint(int c) { return (unsigned)c - 32 < 95; }
int ispunct(int c) { return isgraph(c) && !isalnum(c); }
int isspace(int c) { return c == ' ' || (unsigned)c - 9 < 5; }
int isxdigit(int c) { return isdigit(c) || ((unsigned)c | 32) - 'a' < 6; }
int tolower(int c) { return isupper(c) ? c + 32 : c; }
int toupper(int c) { return islower(c) ? c - 32 : c; }

// Wide characters, in fnmatch.wa with towlower & towupper. Classes are by number
int __wc_is(int class, wint_t c);
int __wc_class(const char *s, int n);
enum { ALNUM, ALPHA, BLANK, CNTRL, DIGIT, GRAPH, LOWER, PRINT, PUNCT, SPACE, UPPER, XDIGIT };
int iswalnum(wint_t c) { return __wc_is(ALNUM, c); }
int iswalpha(wint_t c) { return __wc_is(ALPHA, c); }
int iswblank(wint_t c) { return __wc_is(BLANK, c); }
int iswcntrl(wint_t c) { return __wc_is(CNTRL, c); }
int iswdigit(wint_t c) { return isdigit(c); }
int iswgraph(wint_t c) { return __wc_is(GRAPH, c); }
int iswlower(wint_t c) { return __wc_is(LOWER, c); }
int iswprint(wint_t c) { return __wc_is(PRINT, c); }
int iswpunct(wint_t c) { return __wc_is(PUNCT, c); }
int iswspace(wint_t c) { return __wc_is(SPACE, c); }
int iswupper(wint_t c) { return __wc_is(UPPER, c); }
int iswxdigit(wint_t c) { return isxdigit(c); }
wctype_t wctype(const char *s) { return __wc_class(s, strlen(s)) + 1; }
int iswctype(wint_t c, wctype_t t) { return __wc_is(t - 1, c); }
wctrans_t wctrans(const char *s) { return !strcmp(s, "tolower") ? 1 : !strcmp(s, "toupper") ? 2 : 0; }
wint_t towctrans(wint_t c, wctrans_t t) { return t == 1 ? towlower(c) : t == 2 ? towupper(c) : c; }
