// math.h. sin, exp & the like are the host's, the rest is made from them, so the last digit or two can be off
#include "wax.h"
#include <math.h>

#define M1(name, field) _Import("math", field) double name(double);
#define M2(name, field) _Import("math", field) double name(double, double);
M1(sin, "sin") M1(cos, "cos") M1(tan, "tan") M1(atan, "atan")
M1(__asin, "asin") M1(__acos, "acos") M1(__exp, "exp") M1(__log, "log")
M2(atan2, "atan2") M2(__fmod, "fmod") M2(__pow, "pow")

int signgam;

static double dom(void) { errno = EDOM; return NAN; }
static double range(double v) { errno = ERANGE; return v; }
#define frombits(b) __asm__(double, "f64.reinterpret_i64", b)

int __fpclass(double x) {
	unsigned long long b = bitsof(x) << 1;
	if (b >> 53 == 2047) return b << 11 ? FP_NAN : FP_INFINITE;
	if (!b) return FP_ZERO;
	return b >> 53 ? FP_NORMAL : FP_SUBNORMAL;
}
int __fpclassf(float x) {
	int c = __fpclass(x);
	return c == FP_NORMAL && fabs(x) < 0x1p-126 ? FP_SUBNORMAL : c;
}

double fabs(double x) { return __asm__(double, "f64.abs", x); }
double sqrt(double x) { return x < 0 ? dom() : __asm__(double, "f64.sqrt", x); }
double ceil(double x) { return __asm__(double, "f64.ceil", x); }
double floor(double x) { return __asm__(double, "f64.floor", x); }
double trunc(double x) { return __asm__(double, "f64.trunc", x); }
double rint(double x) { return __asm__(double, "f64.nearest", x); }
double nearbyint(double x) { return __asm__(double, "f64.nearest", x); }
double copysign(double x, double y) { return __asm__(double, "f64.copysign", x, y); }
double round(double x) {
	double t = trunc(x);
	return fabs(x - t) >= 0.5 ? t + copysign(1, x) : t;
}

double asin(double x) { return fabs(x) > 1 ? dom() : __asin(x); }
double acos(double x) { return fabs(x) > 1 ? dom() : __acos(x); }
double exp(double x) {
	double r = __exp(x);
	return (isinf(r) && !isinf(x)) || (r == 0 && !isinf(x)) ? range(r) : r;
}
double log(double x) {
	if (x < 0) return dom();
	return x == 0 ? range(-HUGE_VAL) : __log(x);
}
double fmod(double x, double y) {
	if (isnan(x) || isnan(y)) return x + y;
	return isinf(x) || y == 0 ? dom() : __fmod(x, y);
}
double pow(double x, double y) {
	if (x == 1 || y == 0) return 1;
	if (x == -1 && isinf(y)) return 1;
	double r = __pow(x, y);
	if (isnan(r)) return isnan(x) || isnan(y) ? r : dom();
	if (isinf(r) ? !isinf(x) && !isinf(y) : r == 0 && x != 0 && !isinf(x) && !isinf(y)) errno = ERANGE;
	return r;
}

// The exponent as frexp has it, of a number that isn't 0, infinite or NaN
static int expo(double x) {
	int e = bitsof(x) >> 52 & 2047;
	return e ? e - 1022 : (int)(bitsof(x * 0x1p54) >> 52 & 2047) - 1022 - 54;
}
double frexp(double x, int *e) {
	*e = 0;
	if (fpclassify(x) <= FP_ZERO) return x;
	*e = expo(x);
	if (*e < -1021) x *= 0x1p54;
	return frombits((bitsof(x) & 0x800fffffffffffffull) | 0x3fe0000000000000ull);
}
double scalbn(double x, int n) {
	if (n > 1023) {
		x *= 0x1p1023;
		n -= 1023;
		if (n > 1023) { x *= 0x1p1023; n -= 1023; }
		if (n > 1023) n = 1023;
	} else if (n < -1022) {
		// keeps 53 bits until the last step, so it's only rounded once
		x *= 0x1p-1022 * 0x1p53;
		n += 1022 - 53;
		if (n < -1022) { x *= 0x1p-1022 * 0x1p53; n += 1022 - 53; }
		if (n < -1022) n = -1022;
	}
	return x * frombits((unsigned long long)(n + 1023) << 52);
}
double ldexp(double x, int n) {
	double r = scalbn(x, n);
	return (isinf(r) && !isinf(x)) || (r == 0 && x != 0) ? range(r) : r;
}
double scalbln(double x, long n) { return scalbn(x, n); }
double modf(double x, double *i) {
	*i = trunc(x);
	return copysign(isinf(x) ? 0 : x - *i, x);
}
int ilogb(double x) {
	int c = fpclassify(x);
	if (c <= FP_ZERO) { errno = EDOM; return c == FP_INFINITE ? 2147483647 : FP_ILOGB0; }
	return expo(x) - 1;
}
double logb(double x) {
	int c = fpclassify(x);
	if (c == FP_NAN) return x;
	if (c == FP_INFINITE) return HUGE_VAL;
	return c == FP_ZERO ? range(-HUGE_VAL) : expo(x) - 1;
}

// log(1 + x) & exp(x) - 1 for an x near 0, with what 1 + x loses put back
double log1p(double x) {
	if (x < -1) return dom();
	if (x == -1) return range(-HUGE_VAL);
	if (fabs(x) < 0x1p-53 || isinf(x)) return x;
	double u = 1 + x;
	return fabs(x) > 0.5 ? log(u) : u == 1 ? x : log(u) * x / (u - 1);
}
double expm1(double x) {
	if (fabs(x) < 0x1p-53) return x;
	if (fabs(x) > 0.5) return x < -50 ? -1 : exp(x) - 1;
	double t = x, s = x;
	for (int i = 2; i < 18; i++) s += t *= x / i;
	return s;
}
double log2(double x) {
	int e;
	if (!(x > 0) || isinf(x)) return log(x);
	double m = frexp(x, &e);
	if (m < M_SQRT1_2) { m *= 2; e--; }
	return m == 1 ? e : log(m) * M_LOG2E + e;
}
double exp2(double x) { return pow(2, x); }
double log10(double x) {
	double r = log(x) * M_LOG10E, n = rint(r);
	// powers of ten come out whole
	return n > 0 && n < 23 && fabs(r - n) < 1e-13 && pow(10, n) == x ? n : r;
}
double sinh(double x) {
	double a = fabs(x), r;
	if (a < 22) { r = expm1(a); r = (r + r / (r + 1)) / 2; }
	else if (a < 709) r = exp(a) / 2;
	else { r = exp(a / 2); r = r / 2 * r; if (isinf(r) && !isinf(a)) errno = ERANGE; }
	return copysign(r, x);
}
double cosh(double x) {
	double a = fabs(x), r;
	if (a > 709) return fabs(sinh(a));
	r = exp(a);
	return (r + 1 / r) / 2;
}
double tanh(double x) {
	double a = fabs(x);
	if (isnan(x)) return x;
	double r = a > 22 ? 1 : expm1(2 * a);
	return copysign(a > 22 ? 1 : r / (r + 2), x);
}
double asinh(double x) {
	double a = fabs(x);
	if (isinf(x) || isnan(x)) return x;
	return copysign(a > 0x1p28 ? log(a) + M_LN2 : log1p(a + a * a / (1 + sqrt(a * a + 1))), x);
}
double acosh(double x) {
	if (x < 1) return dom();
	if (x > 0x1p28) return log(x) + M_LN2;
	double t = x - 1;
	return log1p(t + sqrt(2 * t + t * t));
}
double atanh(double x) {
	double a = fabs(x);
	if (a > 1) return dom();
	if (a == 1) return range(copysign(HUGE_VAL, x));
	return copysign(log1p(2 * a / (1 - a)) / 2, x);
}
double cbrt(double x) {
	if (x == 0 || isinf(x) || isnan(x)) return x;
	int e;
	double m = frexp(fabs(x), &e);
	while (e % 3) { m *= 2; e--; }
	double r = __pow(m, 1.0 / 3);
	r -= (r - m / (r * r)) / 3;
	return copysign(scalbn(r, e / 3), x);
}
double hypot(double x, double y) {
	if (isinf(x) || isinf(y)) return HUGE_VAL;
	if (isnan(x) || isnan(y)) return NAN;
	double a = fmax(fabs(x), fabs(y)), b = fmin(fabs(x), fabs(y));
	int e;
	if (b == 0) return a;
	frexp(a, &e);
	a = scalbn(a, -e);
	b = scalbn(b, -e);
	return ldexp(sqrt(a * a + b * b), e);
}

// erf by its series near 0, erfc by a continued fraction further out
static double erfs(double x) {
	double t = x, s = x;
	for (int i = 1; i < 100 && fabs(t) > 1e-18 * fabs(s); i++) {
		t *= -x * x / i;
		s += t / (2 * i + 1);
	}
	return s * M_2_SQRTPI;
}
static double erfcc(double x) {
	double f = x;
	// the smaller x is, the more it takes
	for (int i = 10 + 200 / (x * x); i; i--) f = x + i / 2.0 / f;
	// h * h is exact, as rounding x * x would show
	double h = frombits(bitsof(x) & -1ull << 27);
	return exp(-h * h) * exp((h - x) * (h + x)) / f * (M_2_SQRTPI / 2);
}
double erf(double x) {
	if (isnan(x)) return x;
	if (fabs(x) < 2) return erfs(x);
	return fabs(x) > 6 ? copysign(1, x) : x < 0 ? erfcc(-x) - 1 : 1 - erfcc(x);
}
double erfc(double x) {
	if (isnan(x)) return x;
	if (x < 1) return x < -6 ? 2 : 1 - erf(x);
	return x > 28 ? 0 : erfcc(x);
}

// Lanczos's way, with g 607/128
static double lanczos(double x) {
	static const double c[] = {
		0.99999999999999709182, 57.156235665862923517, -59.597960355475491248, 14.136097974741747174,
		-0.49191381609762019978, .33994649984811888699e-4, .46523628927048575665e-4, -.98374475304879564677e-4,
		.15808870322491248884e-3, -.21026444172410488319e-3, .21743961811521264320e-3, -.16431810653676389022e-3,
		.84418223983852743293e-4, -.26190838401581408670e-4, .36899182659531624704e-5
	};
	double s = c[0];
	for (int i = 1; i < 15; i++) s += c[i] / (x + i);
	return s * 2.5066282746310005 / x;
}
double lgamma(double x) {
	signgam = 1;
	if (isnan(x)) return x;
	if (isinf(x)) return HUGE_VAL;
	if (x <= 0 && x == floor(x)) return range(HUGE_VAL);
	if (x == 1 || x == 2) return 0;
	if (x < 0.5) {
		double s = sin(M_PI * fmod(x, 2));
		if (s < 0) signgam = -1;
		int g = signgam;
		double r = log(M_PI / fabs(s)) - lgamma(1 - x);
		signgam = g;
		return r;
	}
	double t = x + 5.2421875;
	return (x + 0.5) * log(t) - t + log(lanczos(x));
}
double tgamma(double x) {
	if (isnan(x) || (isinf(x) && x > 0)) return x;
	if (x == 0) return range(copysign(HUGE_VAL, x));
	if (x < 0 && x == floor(x)) return dom();
	if (x == floor(x) && x < 24) {
		double r = 1;
		for (int i = 2; i < x; i++) r *= i;
		return r;
	}
	if (x < 0.5) {
		double d = sin(M_PI * fmod(x, 2)) * tgamma(1 - x);
		return isinf(d) ? 0 : M_PI / d;
	}
	if (x > 171.7) return range(HUGE_VAL);
	double t = x + 5.2421875, p = pow(t, (x + 0.5) / 2);
	return p * exp(-t) * p * lanczos(x);
}

double remquo(double x, double y, int *q) {
	*q = 0;
	if (isnan(x) || isnan(y)) return x + y;
	if (isinf(x) || y == 0) return dom();
	if (isinf(y)) return x;
	double a = fabs(x), b = fabs(y);
	int n = 0;
	if (b < 0x1p1020) a = __fmod(a, b * 8);
	if (b < 0x1p1021 && a >= b * 4) { a -= b * 4; n += 4; }
	if (b < 0x1p1022 && a >= b * 2) { a -= b * 2; n += 2; }
	if (a >= b) { a -= b; n++; }
	// half of b may not be a whole number of the smallest steps
	if (b < 0x1p-1021 ? a + a > b || (a + a == b && n & 1) : a > b / 2 || (a == b / 2 && n & 1)) { a -= b; n++; }
	*q = signbit(x) != signbit(y) ? -(n & 7) : n & 7;
	return signbit(x) ? -a : a;
}
double remainder(double x, double y) {
	int q;
	return remquo(x, y, &q);
}
double nextafter(double x, double y) {
	if (isnan(x) || isnan(y)) return NAN;
	if (x == y) return y;
	if (x == 0) return copysign(0x1p-1074, y);
	double r = frombits(bitsof(x) + ((x < y) == (x > 0) ? 1 : -1));
	return fpclassify(r) < FP_NORMAL && fpclassify(r) != FP_NAN && !isinf(x) ? range(r) : r;
}
float nextafterf(float x, float y) {
	union { float f; unsigned b; } u;
	if (isnan(x) || isnan(y)) return NAN;
	if (x == y) return y;
	u.f = x;
	if (x == 0) { u.b = 1; return copysign(u.f, y); }
	u.b += (x < y) == (x > 0) ? 1 : -1;
	return u.f;
}
double nexttoward(double x, long double y) { return nextafter(x, y); }
float nexttowardf(float x, long double y) { return x == y ? x : nextafterf(x, y < x ? -HUGE_VAL : y > x ? HUGE_VAL : NAN); }
double fdim(double x, double y) { return isnan(x) || isnan(y) ? NAN : x > y ? x - y : 0; }
double fmax(double x, double y) { return isnan(x) ? y : isnan(y) ? x : x > y || (x == y && !signbit(x)) ? x : y; }
double fmin(double x, double y) { return isnan(x) ? y : isnan(y) ? x : x < y || (x == y && signbit(x)) ? x : y; }
double nan(const char *s) { (void)s; return NAN; }

// The sum of a & b, with what rounding lost in *e
static double sum(double a, double b, double *e) {
	double s = a + b, t = s - a;
	*e = (a - (s - t)) + (b - t);
	return s;
}
// The sum rounded so its last bit is 1 unless it's exact. Rounding that again gives what one rounding would
static double odd(double a, double b) {
	double e, s = sum(a, b, &e);
	// e is NaN if s is infinite
	if (fabs(e) > 0 && !(bitsof(s) & 1)) s = frombits(bitsof(s) + ((e > 0) == (s > 0) ? 1 : -1));
	return s;
}
double fma(double x, double y, double z) {
	if (fpclassify(x) <= FP_ZERO || fpclassify(y) <= FP_ZERO) return x * y + z;
	// x * y could become infinite, but isn't
	if (fpclassify(z) <= FP_INFINITE) return z;
	if (z == 0) {
		double p = x * y;
		if (fabs(p) > 0x1p-1000 || p == 0) return p == 0 ? p : p + z;
	}
	// scaled so nothing is lost in between
	int ex, ey, ez;
	double a = frexp(x, &ex), b = frexp(y, &ey), c = frexp(z, &ez);
	int e = ex + ey, d = z == 0 ? 0 : ez - e;
	if (d > 110) return z;
	if (d < -220) d = -220;
	c = z == 0 ? 0 : scalbn(c, d);
	// a * b as hi + lo
	double t = a * 134217729, ah = t - (t - a), al = a - ah;
	t = b * 134217729;
	double bh = t - (t - b), bl = b - bh, hi = a * b, lo = al * bl - (hi - ah * bh - al * bh - ah * bl);
	double uh, ul, vh, vl;
	uh = sum(c, lo, &ul);
	vh = sum(hi, uh, &vl);
	double r = odd(ul, vl);
	int er;
	frexp(vh + r, &er);
	if (er + e < -1021) return ldexp(odd(vh, r), e);
	return ldexp(vh + r, e);
}

long long llrint(double x) { return (long long)rint(x); }
long lrint(double x) { return (long)rint(x); }
long long llround(double x) { return (long long)round(x); }
long lround(double x) { return (long)round(x); }

// those for float & long double
#define F1(n) float n##f(float x) { return n(x); } long double n##l(long double x) { return n((double)x); }
#define F2(n) float n##f(float x, float y) { return n(x, y); } long double n##l(long double x, long double y) { return n((double)x, (double)y); }
#define FI(t, n) t n##f(float x) { return n(x); } t n##l(long double x) { return n((double)x); }
F1(acos) F1(asin) F1(atan) F1(cos) F1(sin) F1(tan) F1(acosh) F1(asinh) F1(atanh) F1(cosh) F1(sinh) F1(tanh)
F1(exp) F1(exp2) F1(expm1) F1(log) F1(log10) F1(log1p) F1(log2) F1(logb) F1(cbrt) F1(fabs) F1(sqrt)
F1(erf) F1(erfc) F1(lgamma) F1(tgamma) F1(ceil) F1(floor) F1(nearbyint) F1(rint) F1(round) F1(trunc)
F2(atan2) F2(hypot) F2(pow) F2(fmod) F2(remainder) F2(copysign) F2(fdim) F2(fmax) F2(fmin)
FI(int, ilogb) FI(long, lrint) FI(long, lround) FI(long long, llrint) FI(long long, llround)
long double nextafterl(long double x, long double y) { return nextafter(x, y); }
long double nexttowardl(long double x, long double y) { return nextafter(x, y); }
float frexpf(float x, int *e) { return frexp(x, e); }
long double frexpl(long double x, int *e) { return frexp(x, e); }
float ldexpf(float x, int e) { return ldexp(x, e); }
long double ldexpl(long double x, int e) { return ldexp(x, e); }
float scalbnf(float x, int e) { return scalbn(x, e); }
long double scalbnl(long double x, int e) { return scalbn(x, e); }
float scalblnf(float x, long e) { return scalbn(x, e); }
long double scalblnl(long double x, long e) { return scalbn(x, e); }
float modff(float x, float *i) {
	double d, r = modf(x, &d);
	*i = d;
	return r;
}
long double modfl(long double x, long double *i) { return modf(x, (double *)i); }
float remquof(float x, float y, int *q) { return remquo(x, y, q); }
long double remquol(long double x, long double y, int *q) { return remquo(x, y, q); }
float fmaf(float x, float y, float z) { return odd((double)x * y, z); }
long double fmal(long double x, long double y, long double z) { return fma(x, y, z); }
float nanf(const char *s) { (void)s; return NAN; }
long double nanl(const char *s) { (void)s; return NAN; }
