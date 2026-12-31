# _Complex, <complex.h> & what <tgmath.h> picks for it
cat >t.c <<'X'
#include <complex.h>
#include <math.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#ifdef __STDC_NO_COMPLEX__
#error c17 has them
#endif
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
typedef double _Complex Z;
#define KIND(x) _Generic((x), float _Complex: 1, double _Complex: 2, long double _Complex: 3, default: 0)
static int near(Z a, Z b) { return cabs(a - b) <= 1e-14 * cabs(b); }
// a's & b's parts are the same, with their signs, or NaN in both
static int same1(double a, double b) { return isnan(a) ? isnan(b) : a == b && signbit(a) == signbit(b); }
static int same(Z a, Z b) { return same1(creal(a), creal(b)) && same1(cimag(a), cimag(b)); }

static Z z = 1.5 - 2 * I, list[] = { 1, I, [3] = (1 + 2 * I) * (3 - I) / 5 };
static float _Complex f = 0.1 + 0.2 * I;
static struct { char c; Z z; float _Complex f; } st = { 'a', 3 * I, { 7 } };
double _Complex long unsaid;
static int calls;
static Z *next(void) { calls++; return list; }
static Z twice(Z a, float _Complex b) { a *= 2; return a + b; }
static double _Complex sum(int n, ...) {
	va_list ap;
	Z s = 0;
	va_start(ap, n);
	while (n--) s += va_arg(ap, Z);
	va_end(ap);
	return s;
}
static _Atomic(Z) shared = 2;
static _Atomic double real = 3;

int main(void) {
	T(sizeof(Z) == 16 && sizeof(float _Complex) == 8 && _Alignof(Z) == _Alignof(double) && sizeof unsaid == 2 * sizeof(long double));
	T(creal(z) == 1.5 && cimag(z) == -2 && ((double *)&z)[1] == -2);
	T(list[0] == 1 && list[1] == I && list[2] == 0 && list[3] == 1 + I);
	T(crealf(f) == 0.1f && cimagf(f) == 0.2f && st.z == 3 * I && st.f == 7 && unsaid == 0);
	T(KIND(f) == 1 && KIND(f + 1.0) == 2 && KIND(1.0f * f) == 1 && KIND(f + 1) == 1 && KIND(z + 1.0L) == 3 && KIND(I) == 1 && KIND(1 ? 1.0 : f) == 2);
	T(KIND(CMPLX(1, 2)) == 2 && KIND(CMPLXF(1, 2)) == 1 && KIND(CMPLXL(1, 2)) == 3);
	Z a = 3 + 4 * I, b = 1 - 2 * I;
	T(a + b == 4 + 2 * I && a - b == 2 + 6 * I && a * b == 11 - 2 * I && a / b == -1 + 2 * I);
	T(a + 1 == 4 + 4 * I && 1 - a == -2 - 4 * I && 2 * a == 6 + 8 * I && a / 2 == 1.5 + 2 * I && 25 / a == 3 - 4 * I);
	T(-a == -3 - 4 * I && +a == a && a != b && !(a == 3) && a != 3 && 5 == (Z)5);
	T((int)a == 3 && (float)a == 3 && (_Bool)I && !(_Bool)(0 * a) && (Z)2 == 2);
	double d = a;
	int i = a, n = 0;
	T(d == 3 && i == 3 && (d *= I) == 0 && (i += b) == 4);
	a = b = 2 * I;
	T(a == b && cimag(a) == 2);
	a += 1, a -= I, a *= 1 + I, a /= 2;
	T(a == I);
	*next() += 1;
	T((next()[1] *= 2) == 2 * I && list[0] == 2 && calls == 2);
	a = 1 + 2 * I;
	a = a * a;
	T(a == -3 + 4 * I);
	if (0 * a) n = 1;
	if (I && !(0 * I) && (0 || I)) n += 2;
	for (a = 3; a; a -= 1) n += 4;
	T(n == 14 && (I ? 1 : 0) && (n ? a : I) == 0);
	T(twice(1 + I, I) == 2 + 3 * I && twice(1, 2) == 4 && sum(3, z, (Z)I, CMPLX(0.5, 0)) == 2 - I);
	T((Z){ 1 } == 1 && *&(Z){ I } == I);
	T((shared += I) == 2 + I && (shared *= shared) == 3 + 4 * I && (real *= 2 + I) == 6 && atomic_load(&shared) == a + 3 + 4 * I);
	T(atomic_exchange(&shared, I) == 3 + 4 * I && shared == I);
	volatile Z v = 1;
	v += I;
	T(v == 1 + I);

	// infinite ones & 0
	Z inf = CMPLX(INFINITY, NAN), zero = 0;
	T(isinf(creal(inf * CMPLX(1, 1))) || isinf(cimag(inf * CMPLX(1, 1))));
	T(isinf(creal(CMPLX(1, 1) / zero)) && (1 + I) / inf == 0 && isinf(cabs(inf / (1 + I))));
	T(CMPLX(1e300, 1e300) / CMPLX(1e300, 1e300) == 1 && CMPLX(1e-300, 0) / CMPLX(1e-300, 1e-300) == 0.5 - 0.5 * I);
	T(same(conj(CMPLX(1, 0)), CMPLX(1, -0.0)) && same(-CMPLX(0, 1), CMPLX(-0.0, -1)) && same(CMPLX(0, -0.0), CMPLX(0, -0.0)));

	T(cabs(3 + 4 * I) == 5 && cabs(inf) == INFINITY && carg(-1) == M_PI && carg(CMPLX(-1, -0.0)) == -M_PI && conj(z) == 1.5 + 2 * I);
	T(cproj(z) == z && same(cproj(CMPLX(NAN, -INFINITY)), CMPLX(INFINITY, -0.0)));
	// both sides of the branch cuts
	T(csqrt(-4) == 2 * I && csqrt(CMPLX(-4, -0.0)) == -2 * I && csqrt(3 + 4 * I) == 2 + I && csqrt(CMPLX(1e308, 0)) == sqrt(1e308) && same(csqrt(CMPLX(-0.0, 0)), 0));
	T(same(csqrt(CMPLX(NAN, INFINITY)), CMPLX(INFINITY, INFINITY)) && same(csqrt(CMPLX(-INFINITY, 1)), CMPLX(0, INFINITY)));
	T(near(cexp(M_PI * I), -1) && cexp(0) == 1 && cexp(CMPLX(-INFINITY, NAN)) == 0 && near(cexp(709.875 + 0.8 * I) / 4, exp(700) * cexp(9.875 + 0.8 * I) / 4));
	T(near(clog(-1), M_PI * I) && near(clog(CMPLX(-1, -0.0)), -M_PI * I) && near(clog(I), M_PI_2 * I) && creal(clog(0)) == -INFINITY && near(clog(CMPLX(1, 1e-10)), CMPLX(5e-21, 1e-10)));
	T(near(cpow(I, I), exp(-M_PI_2)) && near(cpow(1 + I, 2), 2 * I) && cpow(0, 0) == 1 && cpow(0, 2) == 0 && near(cpow(2, 10), 1024));
	T(near(casin(2), CMPLX(M_PI_2, log(2 + sqrt(3)))) && near(casin(CMPLX(2, -0.0)), CMPLX(M_PI_2, -log(2 + sqrt(3)))) && near(cacos(2), CMPLX(0, -log(2 + sqrt(3)))));
	T(near(catanh(2), CMPLX(log(3) / 2, M_PI_2)) && near(catan(2 * I), CMPLX(M_PI_2, log(3) / 2)) && near(cacosh(-1), M_PI * I) && near(casinh(I), M_PI_2 * I));
	T(near(cacos(CMPLX(0, 1e200)), CMPLX(M_PI_2, -(log(2) + 200 * log(10)))) && isinf(creal(catanh(1))));
	a = 0.7 - 0.4 * I;
	T(near(csin(a) * csin(a) + ccos(a) * ccos(a), 1) && near(ctan(a), csin(a) / ccos(a)) && near(ccosh(a) + csinh(a), cexp(a)) && near(ctanh(a), csinh(a) / ccosh(a)));
	T(near(casin(csin(a)), a) && near(cacos(ccos(a)), a) && near(catan(ctan(a)), a) && near(casinh(csinh(a)), a) && near(cacosh(ccosh(a)), a) && near(catanh(ctanh(a)), a));
	T(ctanh(1000 + I) == 1 && same(csin(CMPLX(0, 0)), 0) && csin(1) == sin(1) && ccos(1) == cos(1));
	T(cabsf(3 + 4 * I) == 5 && cpowl(2, 2) == 4 && csqrtf(-1) == I && KIND(csinf(f)) == 1 && KIND(csinl(f)) == 3);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c -l m
ok 0 'all right\n' ./t

cat >tg.c <<'X'
#include <tgmath.h>
#include <stdio.h>
#define KIND(x) _Generic((x), float: 1, double: 2, long double: 3, float _Complex: 4, double _Complex: 5, long double _Complex: 6)
int main(void) {
	float f = 1;
	float _Complex fc = -1;
	double _Complex c = -4;
	long double _Complex l = 1;
	printf("%d%d%d%d%d %d%d%d%d%d\n", KIND(sqrt(f)), KIND(sqrt(2)), KIND(sqrt(fc)), KIND(sin(c)), KIND(exp(l)),
		KIND(fabs(fc)), KIND(pow(c, 2)), KIND(pow(f, fc)), KIND(carg(f)), KIND(conj(c)));
	printf("%g %g %g %g\n", cimag(sqrt(c)), sqrt(4), fabs(c), creal(pow(c, 2)));
	return 0;
}
X
ok 0 '' c17 -o tg tg.c -l m
ok 0 '12456 15415\n2 2 4 16\n' ./tg

# what C doesn't let them do
no() { echo "double _Complex z; int *p; struct s { int a; } s; int main(void) { $1; return 0; }" >no.c; bad 1 '' c17 no.c; }
no 'z < 1'
no 'z++'
no 'z % 2'
no '~z'
no 'p = (int *)z'
no 'z = p'
no 's = z'
no 'z + s'
no 'switch (z) {}'
no '_Complex int i'
no '_Complex w'
no 'z.a = 1'
