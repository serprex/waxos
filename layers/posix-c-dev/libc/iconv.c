// iconv, for the sets the locales have: ASCII & UTF-8
#include "wax.h"
#include <iconv.h>
#include <string.h>
#include <strings.h>
#include <wchar.h>

// An iconv_t is these bits. There's nothing to keep between calls
enum { FROM8 = 1, TO8 = 2, IGNORE = 4, DISCARD = 8, OPEN = 16 };

// 1 if the n characters at s name UTF-8, 0 for ASCII, & -1 for others
static int utf8(const char *s, size_t n) {
	static const char names[][6] = { "ASCII", "UTF-8", "UTF8" };
	for (int i = 0; i < 3; i++) if (strlen(names[i]) == n && !strncasecmp(names[i], s, n)) return i > 0;
	return -1;
}
iconv_t iconv_open(const char *to, const char *from) {
	const char *opt = strstr(to, "//");
	int t = utf8(to, opt ? (size_t)(opt - to) : strlen(to)), f = utf8(from, strlen(from)), bits = OPEN;
	if (opt && !strcmp(opt, "//IGNORE")) bits |= IGNORE | DISCARD;
	else if (opt && !strcmp(opt, "//NON_IDENTICAL_DISCARD")) bits |= DISCARD;
	else if (opt && strcmp(opt, "//TRANSLIT")) t = -1;
	if (t < 0 || f < 0) { errno = EINVAL; return (iconv_t)-1; }
	return (iconv_t)(intptr_t)(bits | (f ? FROM8 : 0) | (t ? TO8 : 0));
}
int iconv_close(iconv_t v) { (void)v; return 0; }

size_t iconv(iconv_t v, char **restrict in, size_t *restrict il, char **restrict out, size_t *restrict ol) {
	int bits = (intptr_t)v;
	size_t lost = 0;
	if (!in || !*in) return 0;
	while (*il) {
		const char *p = *in;
		size_t k = 1, n;
		if (*p < 0) {
			wchar_t w;
			mbstate_t st = {0};
			k = bits & FROM8 ? __getutf8(&w, p, *il, &st) : (size_t)-1;
			if (k == (size_t)-2) { errno = EINVAL; return -1; }
			if (k == (size_t)-1) {
				if (!(bits & IGNORE)) { errno = EILSEQ; return -1; }
				++*in;
				--*il;
				continue;
			}
		}
		n = k;
		// ASCII lacks it, so it's a ? or nothing
		if (k > 1 && !(bits & TO8)) { p = "?"; n = !(bits & DISCARD); }
		if (n > *ol) { errno = E2BIG; return -1; }
		lost += p != *in;
		memcpy(*out, p, n);
		*out += n;
		*ol -= n;
		*in += k;
		*il -= k;
	}
	return lost;
}
