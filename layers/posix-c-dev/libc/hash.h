// A hash of the n bytes at v, for tables whose size is a power of 2. memhash in base/str.wa is the same
#include <stddef.h>
static inline unsigned memhash(const void *v, size_t n) {
	const unsigned char *p = v, *e = p + n;
	unsigned long long h = 0, w = 0, k = 0x9e3779b97f4a7c15ull;
	if (n >= 8) {
		for (e -= 8; p < e; p += 8) {
			h = (h ^ *(const unsigned long long *)p) * k;
			h ^= h >> 32;
		}
		// the last 8 can overlap those before
		w = *(const unsigned long long *)e;
	} else if (n >= 4) w = *(const unsigned *)p | (unsigned long long)*(const unsigned *)(e - 4) << 32;
	else if (n) w = p[0] | p[n >> 1] << 8 | e[-1] << 16;
	h = (h ^ w) * k;
	// n comes last, so it can't undo a difference in the bytes
	return ((h ^ h >> 32 ^ n) * k) >> 32;
}
