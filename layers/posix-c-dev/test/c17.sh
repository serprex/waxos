cat >hello.c <<'X'
#include <stdio.h>
int main(int argc, char **argv) {
	printf("hello %d %s\n", argc, argc > 1 ? argv[1] : "-");
	return 3;
}
X
ok 0 '' c17 -o hello hello.c
ok 3 'hello 2 a b\n' ./hello 'a b'
ok 0 '' c17 hello.c
ok 3 'hello 1 -\n' ./a.out

# parts, a library & how it's searched
echo 'int twice(int x) { return x * 2; }' >twice.c
echo 'int never(void) { return missing(); } int missing(void);' >broken.c
echo 'int unused(void); int other(void) { return unused(); }' >other.c
cat >use.c <<'X'
#include <stdio.h>
int twice(int);
int main(void) { printf("%d\n", twice(N)); return 0; }
X
ok 0 '' c17 -c twice.c other.c
ok 0 '' c17 -D N=21 -c use.c
ok 0 '' c17 -o use use.o twice.o
ok 0 '42\n' ./use
ok 0 '' ar -rc libt.a twice.o other.o
ok 0 'twice.o\nother.o\n' ar -t libt.a
ok 0 '' c17 -o use use.o -L . -l t
ok 0 '42\n' ./use
bad 1 '' c17 -o use use.o
bad 1 '' c17 -c broken.c
bad 1 '' c17 nosuch.c
bad 1 '' c17 -o use use.o -l nosuch
bad 2 '' c17
echo 'int main(void) { int *p = "a"; return p' >bad.c
bad 1 '' c17 bad.c

# the preprocessor
cat >pp.c <<'X'
#define CAT(a, b) a ## b
#define STR(x) #x
#define X(x) STR(x)
#define F(x, ...) x: __VA_ARGS__
#define f(a) a + f(a)
CAT(ab, 12) X(CAT(a, b) "q\n") F(1, 2, 3) f(f(1))
#if defined A && A > 2 || 0x10 == 010
yes
#elif 1
no
#endif
X
filt="sed '/^#/d; /^ *$/d; s/  */ /g; s/^ //'"
ok 0 'ab12 "ab \\"q\\\\n\\"" 1: 2, 3 1 + f(1) + f(1 + f(1))\nno\n' c17 -E pp.c
ok 0 'ab12 "ab \\"q\\\\n\\"" 1: 2, 3 1 + f(1) + f(1 + f(1))\nyes\n' c17 -E -D A=3 pp.c
filt=

# _Pragma is ignored, as #pragma is, but not left out of a string
cat >prag.c <<'X'
#define STR(x) #x
#define DO(x) _Pragma(#x)
#define PACK(x) _Pragma("pack 1") x _Pragma("pack 0")
#pragma once
_Pragma("a") _Pragma(L"b")
PACK(struct s { int a; };)
int main(void) { DO(omp "for") for (int i = 0; i < 2; i++) _Pragma("c") ; return sizeof STR(_Pragma("d")) - 12; }
X
ok 0 '' c17 -o prag prag.c
ok 1 '' ./prag
echo '_Pragma(x) int a;' >badprag.c
bad 1 '' c17 -c badprag.c
echo '_Pragma' >badprag.c
bad 1 '' c17 -c badprag.c

# any number of macro parameters. Redis has a macro with more than 127
awk 'BEGIN { printf "#define LAST("; for (i = 1; i <= 300; i++) printf "a%d%s", i, i < 300 ? "," : ") a300\nLAST("; for (i = 1; i <= 300; i++) printf "%d%s", i, i < 300 ? "," : ")\n" }' >many.c
filt="sed '/^#/d'"
ok 0 '300\n' c17 -E many.c
filt=

# the language: each line is checked by the program itself
cat >lang.c <<'X'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <setjmp.h>
#include <stdbool.h>
#include <stddef.h>
#include <limits.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)

typedef struct { int a; double d; char s[5]; } S;
typedef struct { unsigned a : 3; int b : 5; unsigned long long c : 40; unsigned : 0; char d; } Bits;
typedef union { float f; unsigned u; unsigned char c[4]; } U;
static S make(int a) { S s = { a, a * 1.5, "abcd" }; return s; }
static int sum(int n, ...) {
	va_list ap;
	int s = 0;
	va_start(ap, n);
	while (n--) s += va_arg(ap, int);
	va_end(ap);
	return s;
}
static double mixed(const char *f, ...) {
	va_list ap, aq;
	double s = 0;
	va_start(ap, f);
	va_copy(aq, ap);
	for (; *f; f++)
		if (*f == 'd') s += va_arg(ap, double);
		else if (*f == 'l') s += va_arg(ap, long long);
		else s += va_arg(ap, S).d;
	va_end(ap);
	s += va_arg(aq, double);
	va_end(aq);
	return s;
}
static int pick(int x) {
	switch (x) {
	case 1: return 10;
	case 2: x++;
	case 3: return x;
	case -5: return 55;
	case 1000000: return 7;
	default: x = 9; break;
	}
	return x;
}
static int duff(int n) {
	int c = 0, k = (n + 3) / 4;
	switch (n % 4) {
	case 0: do { c++;
	case 3: c++;
	case 2: c++;
	case 1: c++;
		} while (--k > 0);
	}
	return c;
}
static int jumps(int n) {
	int i = 0, s = 0;
again:
	if (i < n) {
		s += i++;
		if (s > 100) goto out;
		goto again;
	}
out:
	return s;
}
static jmp_buf env;
static void thrower(int d) { if (!d) longjmp(env, 42); thrower(d - 1); }
static int catcher(void) {
	volatile int c = 0;
	int r = setjmp(env);
	if (!r) { c = 5; thrower(10); }
	return r + c;
}
static int counted(void) {
	volatile int k = 0;
	if (setjmp(env) < 3) longjmp(env, ++k);
	return k;
}
// setjmp's argument is only evaluated once
static int once(void) {
	static jmp_buf envs[3];
	static int n;
	if (!setjmp(envs[n++])) longjmp(envs[0], 1);
	return n;
}
static int vla(int n) {
	int a[n][n + 1], s = 0;
	for (int i = 0; i < n; i++) for (int j = 0; j <= n; j++) a[i][j] = i * j;
	for (int i = 0; i < n; i++) s += a[i][n];
	return s + sizeof a;
}
static int old(a, b) int a; float b; { return a + (int)b; }
static int list[] = { [3] = 4, [1] = 2, 9 };
static const char *names[] = { "x", "yy", [4] = "z" };
struct N { struct N *n; int v; } second = { 0, 2 }, first = { &second, 1 };
static int (*fp[2])(int) = { pick, duff };
#define KIND(x) _Generic((x), int: 1, float: 2, char *: 3, default: 4)
_Static_assert(sizeof(long long) == 8, "sizes");

int main(void) {
	S s = make(3), t = s;
	t.a++;
	T(s.a == 3 && s.d == 4.5 && !strcmp(t.s, "abcd") && t.a == 4);
	T(make(4).d == 6);
	Bits b = { 5, -3, 1ull << 39 | 7, 'q' };
	b.a += 4; b.b -= 1; b.c >>= 1;
	T(b.a == 1 && b.b == -4 && b.c == (1ull << 38 | 3) && b.d == 'q');
	U u = { .u = 0x3f800000 };
	T(u.f == 1 && u.c[3] == 63);
	T(sum(4, 1, 2, 3, 4) == 10 && mixed("dls", 1.5, 7ll, s) == 14.5);
	T(pick(1) == 10 && pick(2) == 3 && pick(3) == 3 && pick(-5) == 55 && pick(1000000) == 7 && pick(77) == 9);
	T(duff(7) == 7 && duff(8) == 8 && jumps(50) == 105 && jumps(3) == 3);
	T(catcher() == 47 && counted() == 3 && once() == 1);
	T(vla(4) == 24 + 80 && old(3, 4.5f) == 7);
	T(sizeof list / sizeof *list == 5 - 1 && list[1] == 2 && list[2] == 9 && list[3] == 4);
	T(!names[3] && *names[4] == 'z' && first.n->v == 2 && fp[1](9) == 9);
	unsigned char uc = 250; signed char sc = 127; unsigned short us = -1;
	uc += 10; sc++; us >>= 4;
	T(uc == 4 && sc == -128 && us == 4095);
	T(-7 / 2 == -3 && -7 % 2 == -1 && -7u / 2 == 2147483644 && LLONG_MIN < 0 && ULLONG_MAX / 3 == 0x5555555555555555);
	T((1 ? -1 : 0u) > 0 && (char)200 == -56 && (_Bool)0.5 && !(_Bool)0.0 && 3["abcd"] == 'd');
	T(KIND(1) == 1 && KIND(1.f) == 2 && KIND("a") == 3 && KIND(1.0) == 4);
	T(((int[]){ 1, 2, 3 })[2] == 3 && offsetof(S, d) == 8 && sizeof(S) == 24 && _Alignof(double) == 8);
	T(0.1 + 0.2 != 0.3 && 0.1f + 0.2f == 0.3f + 0.f && (float)16777217 == 16777216 && (int)-3.99 == -3);
	T((unsigned long long)-1 == ULLONG_MAX && (double)ULLONG_MAX == 18446744073709551616.0 && (unsigned)4e9 == 4000000000);
	int i = 3, j = (i++, i * 2);
	T(j == 8 && (i <<= 2) == 16 && (i & 24 | 1) == 17 && ~i == -17 && i-- == 16 && --i == 14);
	for (i = 0; i < 10; i++) { if (i == 3) continue; if (i == 6) break; j += i; }
	T(i == 6 && j == 20);
	T(L"\u00e9"[0] == 233 && !strcmp("\xc3\xa9", "é") && "a" "b"[1] == 'b' && '\101' == 'A');
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o lang lang.c
ok 0 'all right\n' ./lang

# __asm__
cat >asm.c <<'X'
#include <stdio.h>
#include <string.h>
static int bad, n;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static int next(void) { return ++n; }
static int stop(int x) { if (x) return x; __asm__(void, "unreachable"); }
int main(void) {
	int a[4] = { 1, 2, 3, -4 };
	double d[2] = { 2.5, 9 };
	T(__asm__(double, "f64.sqrt", d[1]) == 3 && __asm__(double, "f64.nearest", d[0]) == 2);
	T(__asm__(float, "f32.min", 1.5f, 2.f) == 1.5 && __asm__(float, "f32.const -0.5") == -0.5);
	T(__asm__(int, "i32.load offset=4", a) == 2 && __asm__(int, "i32.load offset=0x8 align=1", a) == 3);
	T(__asm__(long long, "i64.load32_s offset=12", a) == -4 && __asm__(int *, "i32.const 4 i32.add", a) == a + 1);
	T(__asm__(int, "i32.sub", next(), next()) == -1 && n == 2);
	T(__asm__(int, "i64.mul " "i64.const 32 i64.shr_u i32.wrap_i64", 1ll << 20, 1ll << 14) == 4);
	T(__asm__(int, "select", 5, 6, 0) == 6 && __asm__(int, "drop", 5, 1.5) == 5);
	T(__asm__(char, "i32.const 200") == -56 && __asm__(_Bool, "i32.const 2") == 1);
	T(__asm__(unsigned, "i32.const 0xffffffff") == -1u && __asm__(long long, "i64.const -0x8000000000000000") < 0);
	T(__asm__(unsigned, "i32.trunc_sat_f64_u", -1.0) == 0 && __asm__(double, "f64.const 0x1p-3") == 0.125);
	__asm__(void, "i32.store offset=4", a, 7);
	__asm__(int, "i32.add", next(), 1);
	T(a[1] == 7 && n == 3 && stop(2) == 2);
	__asm__(void, "memory.copy", a + 2, a, 8);
	T(a[2] == 1 && a[3] == 7);
	__asm__(void, "memory.fill", a, 255, 4);
	T(a[0] == -1 && sizeof __asm__(double, "f64.const 1") == 8);
	T(__asm__(int, "memory.atomic.notify", a, 1) == 0 && __asm__(int, "memory.atomic.notify offset=4 align=4", a, -1) == 0);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o asm asm.c
ok 0 'all right\n' ./asm
for e in '"f64.sqrt", 1' '"i32.add", 1' '"i32.add", 1, 2, 3' '"i32.ad", 1, 2' '"i32.const x"' '"i32.const 4294967296"' '"throw 1", 1' '"f64.const 1"' '"i32.load align=8", 0' '1'; do
	echo "int main(void) { return __asm__(int, $e); }" >bad.c
	bad 1 '' c17 bad.c
done

# small functions go in their callers, from other files too
cat >inl.c <<'X'
#include <endian.h>
double root(double x) { return __asm__(double, "f64.sqrt", x); }
int minus(int a, int b) { return __asm__(int, "i32.sub", b, a); }
long long mix(int a, long long b, int c) { return __asm__(long long, "i64.add", b, (long long)(a * 10 + c)) + b; }
int plain(int a, int b) { return b * 2 - a; }
short low(int x) { return __asm__(short, "i32.const 1 i32.add", x); }
void put(int *p, int v) { __asm__(void, "i32.store", p, v); }
int first(int a, int b) { return a ? __asm__(int, "i32.clz", a) : b; }
int trap(int x) { return __asm__(int, "unreachable"); }
X
cat >inluse.c <<'X'
#include <endian.h>
#include <stdio.h>
#include <string.h>
double root(double);
int minus(int, int), plain(int, int), first(int, int), trap(int);
long long mix(int, long long, int);
short low(int);
void put(int *, int);
static int bad, n;
static int next(void) { return ++n; }
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
int main(int argc, char **argv) {
	int (*f)(int, int) = minus, a[2] = { 0, 5 };
	T(root(root(81)) == 3 && minus(next(), next()) == 1 && n == 2 && f(1, 5) == 4);
	T(minus(minus(1, 5), minus(2, minus(3, 10))) == 1);
	T(mix(1, 100, 2) == 212 && mix(1, mix(2, 3, 4), mix(0, 1, 0)) == 72);
	T(low(32767) == -32768 && first(1, 9) == 31 && first(0, 9) == 9);
	put(a, 7);
	put(a + 1, first(0, minus(2, 5)));
	T(a[0] == 7 && a[1] == 3);
	T(plain(1, plain(2, 3)) == 7);
	root(next());
	T(n == 3);
	T(htobe16(0x1234) == 0x3412 && htobe32(0x12345678) == 0x78563412 && htobe64(0x0102030405060708) == 0x0807060504030201);
	T(htobe16(0xfffe) == 0xfeff && htobe32(0xfffefdfc) == 0xfcfdfeff && htobe64(0xfffefdfcfbfaf9f8) == 0xf8f9fafbfcfdfeff);
	T(htobe32(htobe16(0x1234)) == 0x12340000 && memset(a, 0, 8) == a && !a[1]);
	if (argc > 5) trap(1);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -c inl.c inluse.c
ok 0 '' c17 -o inl inluse.o inl.o
ok 0 'all right\n' ./inl
# one that's only called isn't in the program, & its name neither
echo 'int wrapped(int x) { return __asm__(int, "i32.clz", x); }' >wrapped.c
echo 'int wrapped(int); int main(void) { return wrapped(1); }' >usewrap.c
echo 'int wrapped(int); int main(void) { int (*volatile f)(int) = wrapped; return f(1); }' >ptrwrap.c
ok 0 '' c17 -c wrapped.c
ok 0 '' c17 -o usewrap usewrap.c wrapped.o
ok 31 '' ./usewrap
ok 1 '' grep -q wrapped usewrap
ok 0 '' c17 -o ptrwrap ptrwrap.c wrapped.o
ok 31 '' ./ptrwrap
ok 0 '' grep -q wrapped ptrwrap

# goto: down, which is a jump out of a block, mixed with those that need pieces
cat >goto.c <<'X'
#include <setjmp.h>
#include <stdio.h>
// only down, out of loops & a switch
static int down(int n) {
	int r = 0;
	if (n == 0) goto end;
	for (int i = 0;; i++) {
		if (i == n) goto mid;
		do {
			if (i == 5) goto last;
			switch (i) { case 2: r += 10; break; case 3: goto next; }
			r++;
		} while (0);
next:		r += 100;
	}
mid:
	r += 1000;
	if (n == 2) goto end;
unused:
last:	r += 10000;
end:
	return r;
}
// labels between a switch's cases
static int cases(int n) {
	int r = 0;
	switch (n) {
		if (n) goto two;
	case 0: r = 1; goto two;
	case 1: r = 2; if (n) goto three;
	two: case 2: r += 10; break;
	case 3: three: r += 20; goto out;
	default: r = 5; goto out;
	case 4: r = 7;
	out: r += 100;
	}
	return r;
}
// a label's block would go past a piece
static int mixed(int n) {
	int r = 0;
	if (n == 1) goto b;
a:
	r++;
	if (n == 2) goto b;
	if (r < 3) goto a;
	if (n == 3) goto c;
	r += 10;
b:	r += 100;
	if (n == 4) goto c;
	r += 1000;
c:	return r;
}
// into a loop & an if, & a switch that's only in pieces for its label
static int into(int n) {
	int r = 0, i = 0;
	if (n == 1) goto loop;
	if (n == 2) goto yes;
	if (n > 5) {
yes:		r += 5;
		goto done;
	}
	for (; i < 3; i++) {
		r += 10;
loop:		if (i == 1) goto skip;
		r += 100;
skip:		;
	}
	switch (n) {
	case 3: r += 1000; goto same;
	again: r += 2000; if (r > 9000) break;
	case 4: r += 3000; goto again;
	same: case 5: r += 4000;
	}
done:
	return r;
}
static jmp_buf env;
static int jump(int n) {
	volatile int r = 0;
	if (n == 0) goto end;
	if (setjmp(env)) goto end;
	r = 5;
	if (n == 1) goto out;
	longjmp(env, 1);
out:	r += 10;
end:	return r + 1;
}
int main(void) {
	for (int i = 0; i < 7; i++) printf("%d %d %d %d %d\n", down(i), cases(i), mixed(i), into(i), jump(i));
	return 0;
}
X
ok 0 '' c17 -o goto goto.c
ok 0 '0 11 1113 230 1\n11101 122 1100 220 16\n1202 10 1101 5 6\n11313 120 3 5230 6\n11413 107 113 10230 6\n11514 105 1113 4230 6\n10514 105 1113 5 6\n' ./goto

# goto: up, into a { } further in, & to labels whose blocks would cross. Then small copies, & tests turned round
cat >jump.c <<'X'
#include <stdio.h>
#include <string.h>
#include <setjmp.h>
#include <math.h>

// back to labels at the top, & into a { } of a case, as an interpreter does
static int vm(const char *p) {
	int r = 0, n = 0;
start:
	r += 1000;
	if (n > 3) return -r;
again:
	r += 100;
	for (;;) {
		switch (*p++) {
		case 'a': r++; break;
		case 'b': { if (r % 2) goto ret; r += 2; break; }
		case 'c': n++; goto again;
		case 'd': { n++; { goto start; } }
		case 'e': {
			int k = r;
			if (k > 5000) goto skip;
		ret:
			r += 10;
			if (*p == 'x') return r;
		skip:
			r += 5;
			break;
		}
		case 'f': continue;
		case 'g': { if (n) goto ret2; r += 7; break; }
		case 'h': { r += 3; ret2: r += 4; break; }
		default: return r;
		}
		r += 3;
	}
}
// blocks that would cross, had each opened as late as it can
static int cross(int n) {
	int r = 0;
	if (n == 1) goto in;
	{
		if (n == 2) goto in;
		if (n == 3) goto after;
		r++;
		{
			if (n == 4) goto after;
			if (n == 5) goto deep;
			r += 10;
		deep:
			r += 100;
		in:
			r += 1000;
			if (n == 6) goto after;
		}
		r += 10000;
	after:
		r += 100000;
		if (n == 7) goto out;
	}
	r += 1000000;
out:
	return r;
}
// a label with gotos on both sides, loops in loops, & one that's jumped into
static int both(int n) {
	int r = 0, i = 0;
	if (n & 1) goto mid;
	r = 1;
mid:
	r = r * 3 + 1;
	if (++i < 4) goto mid;
	{
		int j = 0;
	inner:
		if (j++ < n) { r += j; if (r > 400) goto end; goto inner; }
		if (n == 6 && i++ < 9) goto mid;
	}
	if (n == 7) goto into;
	while (i-- > 0) { r++; into: r += 2; if (r % 5 == 0) goto end; }
end:
	return r;
}
// a jump back to a case, in a switch in a loop
static int later(const char *p) {
	int r = 0;
	for (; *p; p++)
		switch (*p) {
		case 'a': jump: r = r * 2 + 1; if (r > 1000) return r; break;
		case 'b': r += 3; if (r & 1) goto jump; goto check;
		case 'c': check: r ^= 5; break;
		case 'd': r -= 2; goto check;
		case 'e': r++; if (r < 20) goto jump;
		default: r += 100;
		}
	return r;
}
static jmp_buf env;
static int kept(void) {
	volatile int n = 0;
	int r = 0;
	for (int i = 0; i < 3; i++) {
		int v = setjmp(env);
		if (v < 2) longjmp(env, v + 1);
		r = r * 10 + i + v;
		n++;
	}
	{ int a = 5; r += a; }
	{ int b; b = n; r += b * 1000; }
	return r;
}
// each round starts with what the last left, in the same places
static int scopes(int n) {
	int s = 0;
	for (int i = 0; i < n; i++) { int z = 0; z += i; s += z; { int y = z; s += y; } { long long y = z; s += y; } }
	for (int i = 0; i < n; i++) { int z = 0; float f = 0; z++; f += z; s += z + f; }
	int late = 0;
	while (late < 3) late++;
	return s * 10 + late;
}

#define S(n) struct s##n { char c[n]; }; static struct s##n g##n[3]; static struct s##n ret##n(struct s##n *p) { return *p; } \
	static int by##n(int x, struct s##n a, int y) { int r = x + y; for (int i = 0; i < n; i++) r = r * 31 + a.c[i]; a.c[0]++; return r; } \
	static void do##n(void) { \
		struct s##n a[3] = {0}, z = { { 1 } }; \
		for (int i = 0; i < n; i++) g##n[1].c[i] = i * 7 + n; \
		a[1] = a[2] = g##n[1]; a[0] = ret##n(&a[1]); a[1] = a[1]; \
		int i = 1; struct s##n *p = a; *++p = ret##n(p); \
		printf(#n " %d %d %d %d %d\n", by##n(1, a[0], 2), by##n(3, *p, 4), by##n(0, (i ? a[2] : z), 1), memcmp(a, a + 1, n), by##n(0, z, 0)); \
	}
S(1) S(2) S(3) S(5) S(8) S(12) S(15) S(16) S(23) S(63) S(64) S(65) S(100)

static int cmp(double a, double b, int i, unsigned u, long long l) {
	int r = 0;
	r = r * 2 + !(a < b); r = r * 2 + !(a >= b); r = r * 2 + !(a == b); r = r * 2 + !(a != b);
	if (!(a > b)) r += 7;
	while (!(a <= b) && r < 1000) r = r * 2 + 1;
	r = r * 2 + !(i < -1); r = r * 2 + !(u < 5); r = r * 2 + !(l > -1); r = r * 2 + !!i; r = r * 2 + !!l; r = r * 2 + (l == 0); r = r * 2 + (0 != i);
	_Bool x = i, y = l, z = a, w = !i, v = i == 0, k = (l != 0) == 0;
	r = r * 2 + x; r = r * 2 + y; r = r * 2 + z; r = r * 2 + w; r = r * 2 + v; r = r * 2 + k;
	r += (!!(i & 6)) + (!(i & 6) == 0) + ((i != 0) + (i != 0)) * 3 + (!l ? 5 : 9) + (i && !(l && !u)) * 11 + !(i || (l && u));
	return r;
}
int main(void) {
	printf("%d %d %d %d %d\n", vm("aabaexq"), vm("abxq"), vm("cacdaebgq"), vm("dddddd"), vm("fahcgaq"));
	for (int i = 0; i < 9; i++) printf("%d %d %d\n", cross(i), both(i), scopes(i));
	printf("%d %d %d\n", later("abcdeabcde"), later("bbdedcba"), later("aeaaaaaaaaaaaaaaaaa"));
	printf("%d %d\n", kept(), kept());
	do1(); do2(); do3(); do5(); do8(); do12(); do15(); do16(); do23(); do63(); do64(); do65(); do100();
	double nan = NAN;
	printf("%d %d %d %d\n", cmp(1, 2, 3, 4, 5), cmp(nan, 1, 0, 9, 0), cmp(2, nan, -4, 0, -1ll << 32), cmp(0, -0., 1, 5, 1ll << 40));
	return 0;
}
X
ok 0 '' c17 -o jump jump.c
ok 0 '1127 1109 2438 -5400 1225\n1111111 130 3\n1111000 50 23\n1111000 130 73\n1100000 55 153\n1100001 140 263\n1111101 67 403\n1101111 428 573\n111111 70 773\n1111111 160 1003\n134 35 1535\n3239 3239\n1 94 218 32 0 1\n2 2954 6798 1032 0 31\n3 92583 211747 33001 0 961\n5 90881648 205398252 33623346 0 923521\n8 1015576863 -1919273693 335518493 0 1742810335\n12 1915953325 742341297 -1792207957 0 129082719\n15 1435157213 -606979495 -1838741729 0 1507551809\n16 726317627 1844589119 -1980301767 0 -510534177\n23 319655681 51628669 453669187 0 1244764481\n63 1565626805 1456841009 1620019703 0 -208698303\n64 1619601635 -1752758041 -989185823 0 2120287199\n65 -609152898 -2073087750 122814528 0 1304393729\n100 -136810527 1543871973 1170331871 0 -1198735265\n111508 11532437 11528073 138122\n' ./jump

# a constant in an index goes in the load, also when what is left is below the array
cat >index.c <<'X'
#include <stdio.h>

struct in { int a, b[4]; short c[6]; };
static struct in many[5];
static int grid[4][8];
static int index_(int *p, int i, unsigned u, struct in *q, char c, signed char *t) {
	int r = p[i + 1] + p[i - 1] * 3 + p[u + 2] + *(p + (i + 1)) + (p + 3)[i] + (p + 1)[-1];
	r += q[i + 1].b[i + 2] + q[i].c[i + 1] * 5 + (q + 1)->b[i] + q[-1].a;
	r += grid[i + 1][i + 2] + (&grid[1][3])[i - 4];
	r += (t + 128)[c] + (t + 128)[c + 1];
	int far[600];
	for (int j = 0; j < 600; j++) far[j] = j;
	r += far[i + 500] + (far + 599)[-i] + far[(u & 7) + 1];
	int *e = p + 5;
	e -= i + 1;
	e += (int)(u + 1);
	return r + (e - p) + (&q[i + 1] - q) + ((char *)&far[7] - (char *)far) + (int)((long long *)(p + 6) - (long long *)p);
}
int main(void) {
	int p[20];
	signed char t[257];
	for (int i = 0; i < 20; i++) p[i] = i * i;
	for (int i = 0; i < 257; i++) t[i] = i * 3;
	for (int i = 0; i < 5; i++) { many[i].a = i; for (int j = 0; j < 4; j++) many[i].b[j] = i * j + 9; for (int j = 0; j < 6; j++) many[i].c[j] = i - j; }
	for (int i = 0; i < 32; i++) grid[i / 8][i % 8] = i * 5;
	printf("%d %d %d\n", index_(p + 2, 1, 1, many + 1, -5, t), index_(p + 2, 0, -1, many + 1, -128, t), index_(p + 2, 1, -2, many + 1, 100, t));
	return 0;
}
X
ok 0 '' c17 -o index index.c
ok 0 '1641 1312 1228\n' ./index

# switches with labels inside, whose cases are close enough for a table
cat >table.c <<'X'
#include <stdio.h>
#define CASES(name, type, lo) \
static int name(type n) { \
	int r = 0; \
	switch (n) { \
	case lo: r = 1; goto six; \
	case lo + 1: r = 2; \
	case lo + 2: r += 3; break; \
	default: r = 4; if (n == lo + 3) goto six; break; \
	case lo + 5: r = 5; \
	six: case lo + 6: r += 60; \
	case lo + 9: r += 100; \
	} \
	return r; \
}
CASES(ints, int, -3)
CASES(top, unsigned, 0xfffffff0u)
CASES(longs, long long, -3)
CASES(tops, unsigned long long, 0xfffffffffffffff0u)
CASES(chars, signed char, -128)
int main(void) {
	for (int i = -1; i < 11; i++) printf("%d %d %d %d %d\n", ints(i - 3), top(i - 16u), longs(i - 3), tops(i - 16ull), chars(i - 128));
	// what's the same as a case in 32 bits isn't one
	printf("%d %d %d\n", longs(0x100000000 - 3), tops(0xfffffff0), ints(2147483647));
	return 0;
}
X
ok 0 '' c17 -o table table.c
ok 0 '4 4 4 4 4\n161 161 161 161 161\n5 5 5 5 5\n3 3 3 3 3\n164 164 164 164 164\n4 4 4 4 4\n165 165 165 165 165\n160 160 160 160 160\n4 4 4 4 4\n4 4 4 4 4\n100 100 100 100 100\n4 4 4 4 4\n4 4 4\n' ./table

# typedef names that are used for other things, & declarators
cat >names.c <<'X'
#include <stdio.h>
typedef int T;
struct T { T T; unsigned x; };
static T add(T T, int y) { return T + y; }
static int call(int (*T)(int, int), int x) { return T(x, 1); }
static int inner(void) { T a = 300; { typedef char T; T c = 200; a += c + sizeof(T); } T: a++; if (a < 250) goto T; return a; }
static int loop(void) { int n = 0; for (T T = 0; T < 3; T++) n += T; T c, d = sizeof c; return n + d; }
static int (*pick(int x))(int, int) { return x ? add : 0; }
static int old(a, b) T a, *b; { return a + *b; }
static int after(int x) { return sizeof (int) * x + sizeof(int) - 1; }
// the name after an if with no else is read before the scope ends
static int late(int x) {
	for (int T = 0; T < 3; T++) if (x) x += T;
	T z = x;
	{ typedef char z; if (x) x++; }
	z = x + z;
	return z;
}
int main(void) {
	struct T s = { 1, 2 };
	s.T++;
	printf("%d %d %d %d %d %d %d %d\n", late(1), s.T, call(add, 4), inner(), loop(), pick(1)(2, 3), old(1, &s.T), after(2));
	return 0;
}
X
ok 0 '' c17 -o names names.c
ok 0 '9 2 5 250 7 5 3 11\n' ./names

# mistakes are told with what was expected
says() {
	echo "$2" >bad.c
	ok 1 "bad.c:1: error: $1\\n" sh -c 'c17 -c bad.c 2>&1'
}
says "';' expected before '}'" 'int f(void) { return 1 }'
says "')' expected before '{'" 'int f(void) { if (1 { } }'
says "']' expected before ';'" 'int f(void) { int a[3; }'
says "expression expected before ';'" 'int x = ;'
says "name expected before '='" 'typedef int T; void f(void) { T = 1; }'
says "'foo' isn't a type" 'foo x;'
says "foo isn't declared. A header may be missing" 'int f(void) { return foo(1); }'
says "too many values" 'int a[2] = { 1, 2, 3 };'
says "no closing \"" 'char *s = "abc;'
says "comment has no end" 'int x; /* abc'

# a header all in #ifndef isn't read again, unless its name is undefined
cat >all.h <<'X'
// all of it
#ifndef ALL
#define ALL
N(1)
#if 0
#else
N(2)
#endif
#endif
X
cat >part.h <<'X'
#ifndef PART
#define PART
N(3)
#else
N(4)
#endif
X
cat >more.h <<'X'
#ifndef MORE
#define MORE
N(5)
#endif
N(6)
X
cat >guard.c <<'X'
#include <stdio.h>
#define N(x) n = n * 10 + x;
int main(void) {
	long long n = 0;
#include "all.h"
#include "all.h"
#include "part.h"
#include "part.h"
#include "more.h"
#include "more.h"
#undef ALL
#include "all.h"
	printf("%lld %d\n", n, __LINE__);
	return 0;
}
X
# each file starts with nothing defined
echo '#define N(x) +x
int two = 0
#include "all.h"
;' >guard2.c
ok 0 '' c17 -o guard guard.c guard2.c
ok 0 '123456612 13\n' ./guard

# c17 makes itself again
csrc=/src/waxos/layers/posix-c-dev/c17
mkdir c17src libc
cp $csrc/*.[chly] c17src
cp $csrc/../libc/hash.h $csrc/../libc/cx.h libc
cd c17src
# the linker
ok 0 '' wa $csrc/link.wa link.o
ok 0 '' yacc -d c.y
ok 0 '' lex c.l
ok 0 '' c17 -o c17b *.c link.o
ok 0 '' c17 -o c17c *.c link.o
ok 0 '' cmp c17b c17c
ok 0 '' ./c17b -o c17d *.c link.o
ok 0 '' cmp c17b c17d
cd ..
cat c17src/counts >>counts

# C & .wa together: calls both ways, data, a static name that C has too, & SIMD
cat >mix.wa <<'X'
object
import func twice:i32 "env" "twice" n:i32
import global shared:i32 "env" "shared" fixed
data text "from wa\0"
data other "other\0"
reserve counts 16
global total:i32 = 5 end
global where:i32 fixed = other end
func strlen:i32 p:i32 q:i32 p q - end
func add:i32 n:i32
	counts 8 + counts 8 + i32.load n + i32.store
	total n + =total
	total
end
func count:i32 counts i32.load offset=8 end
func name:i32 text end
func second:i32 where end
func both:f64 n:i32 x:i64 d:f64 n twice/1 shared i32.load + f64.convert_i32_s x f64.convert_i64_s f64.add d f64.add end
func sum:i32 p:i32
	local v:v128
	p v128.load align=1 =v
	v i32x4.extract_lane 0 v i32x4.extract_lane 3 +
end
func pick:i32 n:i32
	switch n
	case 0 10 return
	case 1 case 2 20 return
	end
	block:i32 $b 30 n 5 == br_if $b drop 40 end
end
export add export count export name export both export sum export pick export text export second
X
cat >mix.c <<'X'
#include <stdio.h>
#include <string.h>
int add(int), count(void), sum(const int *), pick(int);
char *name(void), *second(void);
double both(int, long long, double);
extern char text[8];
int shared = 100;
int twice(int n) { return n * 2; }
static char *const place = text + 5;
static int (*const fs[])(int) = { add, pick, twice };
int main(void) {
	int a[] = { 1, 2, 3, 4 };
	add(1);
	printf("%d %d %s %s %s %zu\n", add(2), count(), name(), second(), place, strlen(name()));
	printf("%g %d %d %d %d %d %d\n", both(4, 1000, 0.5), sum(a), pick(0), fs[1](2), pick(5), pick(6), fs[2](fs[0](1)));
	return 0;
}
X
ok 0 '' wa mix.wa mix.o
ok 0 '' c17 -o mix mix.c mix.o
ok 0 '8 3 from wa other wa 7\n1108.5 5 10 20 30 40 18\n' ./mix
ok 0 '' ar -rc libmix.a mix.o
ok 0 '' c17 -o mix2 mix.c -L . -l mix
ok 0 '' cmp mix mix2
# a .o is the same as its .c
ok 0 '' c17 -c -o mixc.o mix.c
ok 0 '' c17 -o mix2 mixc.o mix.o
ok 0 '' cmp mix mix2
echo 'int add(int, int); int main(void) { return add(1, 2); }' >badsig.c
ok 0 '' wa mix.wa mix.o
echo 'int twice(int n) { return n; } int shared;' >rest.c
bad 1 '' c17 -o badsig badsig.c rest.c mix.o
echo 'double both(int, long long, double); int main(void) { return both(1, 2, 3); }' >undef.c
bad 1 '' c17 -o undef undef.c mix.o
head -c 200 mix.o >cut.o
bad 1 '' c17 -o cut undef.c cut.o
# GC types have no place in C
printf 'object\ntype b array mut i8\nfunc f:i32 strlit b "x" array.len end\nexport f\n' >gc.wa
ok 0 '' wa gc.wa gc.o
echo 'int f(void); int main(void) { return f(); }' >gc.c
bad 1 '' c17 -o gc gc.c gc.o

# -E's #line, & that #line counts from the next line, though it's blank
printf '#line 7 "x.y"\n\nint a = __LINE__;\n' >ln.c
ok 0 '#line 8 "x.y"\nint a = 8;\n' c17 -E ln.c
printf '#include "ln.h"\n\nint b;\n\n\n\n\n\n\n\n\n\nint c;\n' >ln.c
echo 'int h;' >ln.h
ok 0 '#line 1 "ln.h"\nint h;\n#line 3 "ln.c"\nint b;\n#line 13 "ln.c"\nint c;\n' c17 -E ln.c

# structs of one or two numbers or pointers, or arrays of them, are passed, returned & kept as those
cat >small.c <<'X'
#include <setjmp.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
typedef struct { double x, y; } P;
typedef struct { char c; long long l; } M;
typedef struct { signed char c; } One;
typedef struct { One a; struct { float f; } b; } Nest;
typedef struct { P p; int more; } Big;
typedef struct { int *p, n; } Span;
typedef struct { _Bool b; unsigned short u; } Low;
typedef struct { unsigned a : 3, b : 5; } Bits;
typedef struct { _Alignas(16) int a; int b; } Wide;
typedef union { int i; float f; } U;
typedef struct { float f[2]; } Two;
typedef struct { char s[2]; } Str;
typedef struct { One o[1][2]; } Deep;
typedef union { short s; float f; int i; unsigned char c[4]; } Half;
typedef union { int i; double d; long long l; struct { int a, b; } p; } Wider;
typedef struct { int kind; union { int i; float f; unsigned char c[4]; } u; } Tagged;
typedef union { M m; long long l[2]; } Gap;
typedef union { M m; } Only;
struct late;
struct late made(int);
static struct late (*volatile early)(int) = made;
struct late { int a; double b; };

static P swap(P p) { return (P){ p.y, p.x }; }
static P add(P a, P b) { a.x += b.x; a.y += b.y; return a; }
static M m(char c, long long l) { M r = { c, l }; return r; }
static One one(int c) { return (One){ c }; }
static Nest nest(One a, float f) { Nest n; n.a = a; n.b.f = f; return n; }
static Big big(P p, int n) { return (Big){ p, n }; }
static Low low(Low l) { l.b = !l.b; l.u--; return l; }
static Bits bits(Bits b) { b.a++; return b; }
static U u(U a) { a.i++; return a; }
static Wide wide(Wide w) { return ((size_t)&w & 15) ? (Wide){ 0 } : (Wide){ w.b, w.a }; }
static int sum(Span s) { int r = 0; while (s.n--) r += *s.p++; return r; }
static double old(p, f, o) P p; float f; One o; { return p.x + p.y * 10 + f * 100 + o.c * 1000; }
static double unknown();
static P fact(int n, P p) { return n ? fact(n - 1, (P){ p.x * n, p.y + 1 }) : p; }
static void change(P *p) { double x = p->x; p->x = p->y; p->y = x; }
static double all(int n, ...) {
	va_list ap;
	double r = 0;
	va_start(ap, n);
	while (n--) { P p = va_arg(ap, P); One o = va_arg(ap, One); r = r * 10 + p.x + p.y * o.c; }
	va_end(ap);
	return r;
}
static Two two(Two t) { float f = t.f[0]; t.f[0] = t.f[1]; t.f[1] = f; return t; }
static Str str(int i) { Str s = { "a" }; s.s[i] = 'z'; return s; }
static Deep deep(Deep d) { d.o[0][1].c++; return d; }
static Half half(Half h) { h.f++; return h; }
static Wider wider(Wider w, int neg) { if (neg) w.l ^= 1ull << 63; return w; }
static Tagged tagged(int k, float f) { Tagged t; t.kind = k; if (k) t.u.f = f; else t.u.i = f; return t; }
static Tagged again(Tagged t) { t.kind++; return t; }
static Gap gap(Gap g) { g.l[0]++; return g; }
static Only only(Only o) { o.m.l += o.m.c; return o; }
static int anyargs(int n, ...) {
	va_list ap;
	int r = 0;
	va_start(ap, n);
	while (n--) r = r * 10 + va_arg(ap, Half).i;
	va_end(ap);
	return r;
}
static int calls;
static P *next(P *p) { calls++; return p; }
static P none(int n) { if (n) return (P){ n, n }; }
static P global = { 1, 2 }, list[3] = { { 1, 2 }, [2] = { 5, 6 } };
static P (*const table[])(P) = { swap };
static P taken(P p) { P *q = &p; q->x = 9; return p; }
static P jumped(P p) {
	static jmp_buf e;
	volatile P v = p;
	if (setjmp(e)) return (P){ v.x, v.y + 1 };
	v.x = 7;
	longjmp(e, 1);
}
static P pick(int n, P p) {
	switch (n) { case 0: return p; case 1: { P q = swap(p); return q; } default: { P z = { 0 }; if (n == 2) z.y = 4; return z; } }
}
static P jump(int n) {
	P p = { 0, 0 };
again:
	p.x += n;
	if (n & 1) goto odd;
	p.y++;
odd:
	if (--n > 0) goto again;
	return p;
}
double unknown(a, b) P a, b; { return a.x - b.y; }

int main(void) {
	P a = { 1, 2 }, b, *q = &global;
	b = a;
	b.x = 3;
	T(a.x == 1 && b.x == 3 && b.y == 2);
	b = swap(a);
	T(b.x == 2 && b.y == 1 && swap(a).x == 2 && swap(a).y == 1);
	a = (P){ a.y, a.x };
	T(a.x == 2 && a.y == 1);
	a = b = add(a, (P){ 10, 20 });
	T(a.x == 12 && a.y == 21 && b.x == 12 && (a = swap(b)).y == 12 && a.x == 21);
	T(add(swap(a), swap(swap(a))).x == 33 && table[0](a).x == 12);
	T((a.x > 1 ? a : b).x == 21 && (a.x < 1 ? a : b).x == 12 && (calls++, a).y == 12);
	*next(q) = a;
	T(calls == 2 && global.x == 21 && (*next(&list[1]) = swap(global)).y == 21 && list[1].x == 12 && list[0].y == 2 && list[2].x == 5);
	q->x += 2, a.x++, a.y *= 2;
	T(global.x == 23 && a.x++ == 22 && a.x == 23 && a.y == 24 && --a.y == 23);
	change(&a);
	T(taken(a).x == 9 && taken(a).y == a.y && a.x == 23);
	list[0] = list[2], list[2] = *q;
	T(list[0].y == 6 && list[2].x == 23);

	M v = m(-3, 1ll << 40);
	T(v.c == -3 && v.l == 1ll << 40 && m(300, 1).c == (char)300 && m(1, 2).l == 2);
	v.c = 200;
	T(v.c == (char)200 && (v.c += 100) == (char)(200 + 100));
	Nest n = nest(one(130), 0.1);
	T(n.a.c == (signed char)130 && n.b.f == 0.1f && nest(one(5), 2).b.f == 2 && nest(one(5), 2).a.c == 5 && one(7).c == 7);
	One o = n.a;
	n.a = one(9);
	T(o.c == (signed char)130 && n.a.c == 9 && n.b.f == 0.1f);
	Big g = big((P){ 4, 5 }, 6);
	T(g.p.x == 4 && g.more == 6 && big(a, 1).p.y == a.y && swap(big(swap(a), 1).p).x == a.x);
	g.p = swap(g.p);
	P c = g.p;
	T(c.x == 5 && c.y == 4 && g.more == 6);
	Low l = low((Low){ 2, 0 });
	T(l.b == 0 && l.u == 65535 && low(l).b == 1);
	T(bits((Bits){ 7, 3 }).a == 0 && bits((Bits){ 7, 3 }).b == 3 && u((U){ 4 }).i == 5);
	Wide w = wide((Wide){ 1, 2 });
	T(w.a == 2 && w.b == 1 && sizeof(Wide) == 16);
	T(sum((Span){ (int[]){ 1, 2, 3 }, 3 }) == 6 && sum((Span){ 0 }) == 0);

	int k = 1;
	Two tw = two((Two){ { 1, 2 } });
	T(tw.f[0] == 2 && tw.f[k] == 1 && two(tw).f[k] == 2 && two(two(tw)).f[0] == 2 && (k ? two(tw) : tw).f[0] == 1);
	T(!strcmp(str(0).s, "z") && str(1).s[k] == 'z' && str(1).s[0] == 'a' && ((Str){ "b" }).s[0] == 'b');
	T(deep((Deep){ { { { 1 }, { 2 } } } }).o[0][k].c == 3 && deep((Deep){ 0 }).o[0][0].c == 0);

	T(old((P){ 1, 2 }, 3.0f, one(4)) == 4321 && unknown((P){ 5, 0 }, (P){ 0, 3 }) == 2);
	T(fact(5, (P){ 1, 0 }).x == 120 && fact(5, (P){ 1, 0 }).y == 5);
	T(all(2, (P){ 1, 2 }, one(3), swap((P){ 4, 5 }), (One){ 1 }) == 79);
	T(jumped((P){ 1, 2 }).x == 7 && jumped((P){ 1, 2 }).y == 3 && none(3).y == 3);
	none(0);
	T(pick(0, a).x == a.x && pick(1, a).x == a.y && pick(2, a).x == 0 && pick(2, a).y == 4 && pick(3, a).y == 0);
	T(jump(4).x == 10 && jump(4).y == 2);
	T(early(3).a == 3 && made(3).b == 1.5);

	// a union is passed as its largest member
	Half hf = half((Half){ .i = 0x40000000 });
	T(hf.f == 3 && half(hf).f == 4 && half((Half){ .f = 1 }).i == 0x40000000 && half((Half){ .f = 1 }).c[3] == 0x40);
	T(wider((Wider){ .d = 1 }, 1).d == -1 && wider((Wider){ .l = 5 }, 0).l == 5 && wider((Wider){ .d = 1 }, 0).p.b == 0x3ff00000);
	Tagged tg = tagged(1, 2.5f), *tp = &tg;
	T(tg.kind == 1 && tg.u.f == 2.5f && tagged(0, 7).u.i == 7 && tagged(1, 1).u.i == 0x3f800000 && tagged(1, 1).u.c[k + 2] == 0x3f);
	tg = again(*tp);
	T(tg.kind == 2 && tg.u.f == 2.5f && again(again(tg)).kind == 4 && (k ? again(tg) : tg).u.i == 0x40200000);
	// one with a gap in its largest member isn't, as another can have something there
	Gap gp = gap((Gap){ .l = { -2, 3 } });
	T(gp.l[0] == -1 && gp.l[1] == 3 && gap(gp).l[0] == 0);
	T(only((Only){ { 3, 4 } }).m.l == 7 && only((Only){ { 3, 4 } }).m.c == 3);
	// each time round what isn't given is 0 again
	for (int i = 0; i < 3; i++) {
		Wider z = { 1 };
		T(z.l == 1);
		z.l = -1;
	}
	T(anyargs(2, (Half){ .i = 3 }, (Half){ .i = 4 }) == 34);

	// each time round it's 0 again
	for (int i = 0; i < 3; i++) {
		P z = { 0 }, h = { .y = i };
		T(z.x == 0 && z.y == 0 && h.x == 0 && h.y == i);
		z.x = z.y = h.x = i + 1;
	}
	((P){ 1, 2 }).x = 3;
	T((((P){ 1, 2 }).y += 3) == 5 && ((int){ 4 } += 2) == 6 && ((P){ 1, 2 } = a).x == a.x);
	T(offsetof(Nest, b.f) == 4 && sizeof a == 16 && !memcmp(&a, &(P){ a.x, a.y }, sizeof a));
	_Atomic P at = { 1, 2 };
	P was = atomic_exchange(&at, a);
	T(was.x == 1 && was.y == 2 && atomic_load(&at).y == a.y);
	at = swap(at);
	b = at;
	T(b.x == a.y);
	struct { _Atomic int n; int k; } t = { 1, 2 };
	t.n += 4;
	T(atomic_fetch_add(&t.n, 1) == 5 && t.n == 6 && t.k == 2);
	volatile P vol = { 1, 2 };
	vol;
	vol.x++;
	b = vol;
	T(b.x == 2 && b.y == 2);
	puts(bad ? "bad" : "all right");
	return bad;
}
struct late made(int n) { return (struct late){ n, n / 2.0 }; }
X
ok 0 '' c17 -o small small.c
ok 0 'all right\n' ./small
