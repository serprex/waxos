// iconv. iconv.wa does the work
#include "wax.h"
#include <iconv.h>

int __iconvopen(const char *to, const char *from);
int __iconvrun(int bits, char **in, size_t *il, char **out, size_t *ol);

iconv_t iconv_open(const char *to, const char *from) {
	int bits = __iconvopen(to, from);
	if (bits < 0) errno = EINVAL;
	return (iconv_t)(intptr_t)bits;
}
int iconv_close(iconv_t v) { (void)v; return 0; }

size_t iconv(iconv_t v, char **restrict in, size_t *restrict il, char **restrict out, size_t *restrict ol) {
	if (!in || !*in) return 0;
	int n = __iconvrun((intptr_t)v, in, il, out, ol);
	if (n < 0) { errno = -n; return -1; }
	return n;
}
