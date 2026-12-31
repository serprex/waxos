// complex.h. Made from what math.c has
#include "wax.h"
#include <complex.h>
#include "cx.h"

typedef double _Complex Cd;
#define UNPACK(z) double x = z, y = cimag(z)

// what c17 calls for * & /
Cd __cxmul(double a, double b, double c, double d) {
	double r[2];
	cxmul(a, b, c, d, r);
	return CMPLX(r[0], r[1]);
}
Cd __cxdiv(double a, double b, double c, double d) {
	double r[2];
	cxdiv(a, b, c, d, r);
	return CMPLX(r[0], r[1]);
}

double creal(Cd z) { return z; }
double cimag(Cd z) { return ((double *)&z)[1]; }
double cabs(Cd z) { return hypot(z, cimag(z)); }
double carg(Cd z) { return atan2(cimag(z), z); }
Cd conj(Cd z) { return CMPLX(creal(z), -cimag(z)); }
Cd cproj(Cd z) {
	UNPACK(z);
	return isinf(x) || isinf(y) ? CMPLX(HUGE_VAL, copysign(0, y)) : z;
}
static Cd muli(Cd z) { return CMPLX(-cimag(z), creal(z)); }
static Cd divi(Cd z) { return CMPLX(cimag(z), -creal(z)); }

// e^x * (a + bi), where e^x alone may be too large
static Cd grown(double x, double a, double b) {
	if (x < 709 || isinf(x)) { x = exp(x); return CMPLX(x * a, x * b); }
	double h = exp(x / 2);
	a = a * h * h;
	b = b * h * h;
	if (isinf(a) || isinf(b)) errno = ERANGE;
	return CMPLX(a, b);
}
Cd cexp(Cd z) {
	UNPACK(z);
	if (y == 0) return CMPLX(exp(x), y);
	if (isinf(x) && !isfinite(y)) return x < 0 ? 0 : CMPLX(x, NAN);
	return grown(x, cos(y), sin(y));
}
Cd clog(Cd z) {
	UNPACK(z);
	double a = fmax(fabs(x), fabs(y)), b = fmin(fabs(x), fabs(y)), r;
	// near 1 the log is small, & hypot would round most of it off
	if (a > 0.5 && a < 1.5 && !isnan(x + y)) r = log1p((a - 1) * (a + 1) + b * b) / 2;
	else if (a > 0x1p1000 && !isinf(a)) r = log(hypot(x / 4, y / 4)) + 2 * M_LN2;
	else r = log(hypot(x, y));
	return CMPLX(r, atan2(y, x));
}
Cd csqrt(Cd z) {
	UNPACK(z);
	if (x == 0 && y == 0) return CMPLX(0, y);
	if (isinf(y)) return CMPLX(HUGE_VAL, y);
	if (isinf(x)) {
		double o = isnan(y) ? y : 0;
		return x > 0 ? CMPLX(x, copysign(o, y)) : CMPLX(o, copysign(x, y));
	}
	double a = fmax(fabs(x), fabs(y)), k = 1;
	if (a > 0x1p1000) { x /= 16; y /= 16; k = 4; }
	else if (a < 0x1p-900) { x *= 0x1p200; y *= 0x1p200; k = 0x1p-100; }
	double t = sqrt((fabs(x) + hypot(x, y)) / 2);
	return x >= 0 ? CMPLX(t * k, y / (2 * t) * k) : CMPLX(fabs(y) / (2 * t) * k, copysign(t * k, y));
}
Cd cpow(Cd z, Cd w) {
	UNPACK(w);
	if (x == 0 && y == 0) return 1;
	if (z == 0) {
		if (x > 0) return 0;
		errno = ERANGE;
		return HUGE_VAL;
	}
	double l = clog(z), a = carg(z), t = x * a + y * l;
	return y == 0 ? pow(cabs(z), x) * CMPLX(cos(t), sin(t)) : grown(x * l - y * a, cos(t), sin(t));
}

Cd csinh(Cd z) {
	UNPACK(z);
	if (y == 0) return CMPLX(sinh(x), y);
	if (fabs(x) < 40) return CMPLX(sinh(x) * cos(y), cosh(x) * sin(y));
	return grown(fabs(x), copysign(0.5, x) * cos(y), sin(y) / 2);
}
Cd ccosh(Cd z) {
	UNPACK(z);
	if (y == 0) return CMPLX(cosh(x), copysign(1, x) * y);
	if (fabs(x) < 40) return CMPLX(cosh(x) * cos(y), sinh(x) * sin(y));
	return grown(fabs(x), cos(y) / 2, copysign(0.5, x) * sin(y));
}
Cd ctanh(Cd z) {
	UNPACK(z);
	if (y == 0) return CMPLX(tanh(x), y);
	if (fabs(x) > 22) return CMPLX(copysign(1, x), isfinite(y) ? 2 * sin(2 * y) * exp(-2 * fabs(x)) : 0);
	double t = tan(y), s = sinh(x), b = 1 + t * t, d = 1 + b * s * s;
	return CMPLX(b * cosh(x) * s / d, t / d);
}
Cd csin(Cd z) { return divi(csinh(muli(z))); }
Cd ccos(Cd z) { return ccosh(muli(z)); }
Cd ctan(Cd z) { return divi(ctanh(muli(z))); }

// Kahan's, from "Branch cuts for complex elementary functions". Far out they're a log
#define FAR(x, y) (fabs(x) > 0x1p60 || fabs(y) > 0x1p60)
static double far(Cd z, double y) { return copysign(creal(clog(z)) + M_LN2, y); }
Cd casin(Cd z) {
	UNPACK(z);
	if (FAR(x, y)) return CMPLX(atan2(x, fabs(y)), far(z, y));
	Cd a = csqrt(CMPLX(1 - x, -y)), b = csqrt(CMPLX(1 + x, y));
	double ar = a, ai = cimag(a), br = b, bi = cimag(b);
	return CMPLX(atan2(x, ar * br - ai * bi), asinh(ar * bi - ai * br));
}
Cd cacos(Cd z) {
	UNPACK(z);
	if (FAR(x, y)) return CMPLX(atan2(fabs(y), x), far(z, -y));
	Cd a = csqrt(CMPLX(1 - x, -y)), b = csqrt(CMPLX(1 + x, y));
	double ar = a, ai = cimag(a), br = b, bi = cimag(b);
	return CMPLX(2 * atan2(ar, br), asinh(br * ai - bi * ar));
}
Cd catanh(Cd z) {
	UNPACK(z);
	double a = fabs(x), r, i;
	if (FAR(x, y)) {
		double h = hypot(x, y);
		r = isinf(h) ? 0 : a / h / h;
		i = copysign(M_PI_2, y);
	} else {
		r = a == 1 && y == 0 ? atanh(a) : log1p(4 * a / ((1 - a) * (1 - a) + y * y)) / 4;
		i = atan2(2 * y, (1 - a) * (1 + a) - y * y) / 2;
	}
	return CMPLX(copysign(r, x), i);
}
Cd casinh(Cd z) { return divi(casin(muli(z))); }
Cd catan(Cd z) { return divi(catanh(muli(z))); }
Cd cacosh(Cd z) {
	Cd w = cacos(z);
	return CMPLX(fabs(cimag(w)), copysign(creal(w), cimag(z)));
}

// those for float & long double
#define R1(n) float n##f(float _Complex z) { return n(z); } long double n##l(long double _Complex z) { return n(z); }
#define C1(n) float _Complex n##f(float _Complex z) { return n(z); } long double _Complex n##l(long double _Complex z) { return n(z); }
R1(creal) R1(cimag) R1(cabs) R1(carg)
C1(conj) C1(cproj) C1(cexp) C1(clog) C1(csqrt) C1(csinh) C1(ccosh) C1(ctanh) C1(csin) C1(ccos) C1(ctan)
C1(casin) C1(cacos) C1(catan) C1(casinh) C1(cacosh) C1(catanh)
float _Complex cpowf(float _Complex z, float _Complex w) { return cpow(z, w); }
long double _Complex cpowl(long double _Complex z, long double _Complex w) { return cpow(z, w); }
