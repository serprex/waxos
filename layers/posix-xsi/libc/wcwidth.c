// How many columns wide characters take
#include <wchar.h>
#include <wctype.h>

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
