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

// Wide characters have classes only in ASCII, & cases also in Latin-1, Greek & Cyrillic. All others print
int iswdigit(wint_t c) { return isdigit(c); }
int iswxdigit(wint_t c) { return isxdigit(c); }
int iswblank(wint_t c) { return isblank(c); }
int iswcntrl(wint_t c) { return c < 32 || c - 127 < 33; }
int iswspace(wint_t c) { return isspace(c) || c == 0x3000 || c == 0x1680 || (c - 0x2000 < 11 && c != 0x2007) || c == 0x2028 || c == 0x2029 || c == 0x205f; }
int iswprint(wint_t c) { return c < 128 ? isprint(c) : c >= 160 && c < 0x110000 && c - 0xd800 >= 0x800; }
int iswgraph(wint_t c) { return iswprint(c) && !iswspace(c); }
wint_t towlower(wint_t c) {
	if (c < 128) return tolower(c);
	if ((c - 0xc0 < 31 && c != 0xd7) || (c - 0x391 < 25 && c != 0x3a2) || c - 0x410 < 32) return c + 32;
	if (c - 0x400 < 16) return c + 80;
	return c;
}
wint_t towupper(wint_t c) {
	if (c < 128) return toupper(c);
	if ((c - 0xe0 < 31 && c != 0xf7) || (c - 0x3b1 < 25 && c != 0x3c2) || c - 0x430 < 32) return c - 32;
	if (c - 0x450 < 16) return c - 80;
	return c;
}
int iswupper(wint_t c) { return towlower(c) != c; }
int iswlower(wint_t c) { return towupper(c) != c || c == 0xdf; }
int iswalpha(wint_t c) { return c < 128 ? isalpha(c) : c >= 0xc0 && c != 0xd7 && c != 0xf7 && iswprint(c) && !iswspace(c) && c - 0x2000 >= 0x70; }
int iswalnum(wint_t c) { return iswalpha(c) || iswdigit(c); }
int iswpunct(wint_t c) { return iswgraph(c) && !iswalnum(c); }

static int (*const tests[])(wint_t) = { iswalnum, iswalpha, iswblank, iswcntrl, iswdigit, iswgraph, iswlower, iswprint, iswpunct, iswspace, iswupper, iswxdigit };
wctype_t wctype(const char *s) {
	static const char names[][8] = { "alnum", "alpha", "blank", "cntrl", "digit", "graph", "lower", "print", "punct", "space", "upper", "xdigit" };
	for (int i = 0; i < 12; i++)
		if (!strcmp(names[i], s)) return i + 1;
	return 0;
}
int iswctype(wint_t c, wctype_t t) { return t > 0 && t < 13 && tests[t - 1](c); }
wctrans_t wctrans(const char *s) { return !strcmp(s, "tolower") ? 1 : !strcmp(s, "toupper") ? 2 : 0; }
wint_t towctrans(wint_t c, wctrans_t t) { return t == 1 ? towlower(c) : t == 2 ? towupper(c) : c; }
