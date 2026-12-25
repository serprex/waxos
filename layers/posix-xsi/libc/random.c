// random, which takes the place of posix-c-dev's: each number is the sum of two earlier ones.
// The first word of a state says how many numbers it has & where we are in it
#include "../../posix-c-dev/libc/wax.h"
#include <stdlib.h>

static unsigned usual[32];
static unsigned *st;
static Lock lock;
// for 8, 32, 64, 128 & 256 bytes: how many numbers, & how far apart the two are
static const unsigned char deg[] = { 1, 7, 15, 31, 63 }, sep[] = { 0, 3, 1, 3, 1 };

static long next(void);
static void fill(unsigned *s, int type, unsigned seed) {
	int n = deg[type];
	s[1] = seed ? seed : 1;
	for (int i = 2; i <= n; i++) s[i] = s[i - 1] * 16807ull % 2147483647;
	*s = type;
	st = s;
	// the first ones are too alike
	if (type) for (int i = 0; i < n * 10; i++) next();
}
static long next(void) {
	int type = *st & 255, at = *st >> 8, n = deg[type];
	unsigned *s = st + 1;
	if (!type) return s[0] = (s[0] * 1103515245u + 12345) & 0x7fffffff;
	unsigned v = s[at] += s[(at + n - sep[type]) % n];
	*st = type | (at + 1) % n << 8;
	return v >> 1;
}
long random(void) {
	TAKE(&lock);
	if (!st) fill(usual, 3, 1);
	long r = next();
	GIVE(&lock);
	return r;
}
void srandom(unsigned seed) {
	TAKE(&lock);
	if (st) fill(st, *st & 255, seed);
	else fill(usual, 3, seed);
	GIVE(&lock);
}
char *initstate(unsigned seed, char *p, size_t n) {
	if (n < 8) return NULL;
	TAKE(&lock);
	if (!st) fill(usual, 3, 1);
	char *old = (char *)st;
	fill((unsigned *)p, n < 32 ? 0 : n < 64 ? 1 : n < 128 ? 2 : n < 256 ? 3 : 4, seed);
	GIVE(&lock);
	return old;
}
char *setstate(char *p) {
	unsigned *s = (unsigned *)p;
	int type = *s & 255;
	if (type > 4 || *s >> 8 >= deg[type]) return NULL;
	TAKE(&lock);
	if (!st) fill(usual, 3, 1);
	char *old = (char *)st;
	st = s;
	GIVE(&lock);
	return old;
}
