// drand48 & the rest: X is next X * a + c, kept to 48 bits
#include <stdlib.h>

typedef unsigned long long U;
typedef unsigned short S;
#define MASK 0xffffffffffffull
static U x = 0x1234abcd330e, a = 0x5deece66d;
static unsigned c = 11;

static U join(const S *s) { return s[0] | (U)s[1] << 16 | (U)s[2] << 32; }
static void split(U v, S *s) { s[0] = v; s[1] = v >> 16; s[2] = v >> 32; }
static U next(void) { return x = (x * a + c) & MASK; }
static U step(S *s) {
	U v = (join(s) * a + c) & MASK;
	split(v, s);
	return v;
}
double drand48(void) { return next() * 0x1p-48; }
double erand48(S *s) { return step(s) * 0x1p-48; }
long lrand48(void) { return next() >> 17; }
long nrand48(S *s) { return step(s) >> 17; }
long mrand48(void) { return (int)(next() >> 16); }
long jrand48(S *s) { return (int)(step(s) >> 16); }
static void usual(void) { a = 0x5deece66d; c = 11; }
void srand48(long s) { x = (U)(unsigned)s << 16 | 0x330e; usual(); }
S *seed48(S *s) {
	static S old[3];
	U v = join(s);
	split(x, old);
	x = v;
	usual();
	return old;
}
void lcong48(S *p) { x = join(p); a = join(p + 3); c = p[6]; }
