// Complex * & /, for c17's constants & for programs. When the plain formula gives NaN for something infinite, it's put right
#include <math.h>

static double boxed(double x) { return copysign(isinf(x) ? 1 : 0, x); }
static double zeroed(double x) { return isnan(x) ? copysign(0, x) : x; }

// Returned in registers, as a small struct is
typedef struct { double re, im; } Parts;

Parts __cxmul(double a, double b, double c, double d) {
	Parts r;
	double ac = a * c, bd = b * d, ad = a * d, bc = b * c;
	r.re = ac - bd;
	r.im = ad + bc;
	if (r.re == r.re || r.im == r.im) return r; // not both NaN
	int again = 0;
	if (isinf(a) || isinf(b)) {
		a = boxed(a);
		b = boxed(b);
		c = zeroed(c);
		d = zeroed(d);
		again = 1;
	}
	if (isinf(c) || isinf(d)) {
		c = boxed(c);
		d = boxed(d);
		a = zeroed(a);
		b = zeroed(b);
		again = 1;
	}
	if (!again && (isinf(ac) || isinf(bd) || isinf(ad) || isinf(bc))) {
		a = zeroed(a);
		b = zeroed(b);
		c = zeroed(c);
		d = zeroed(d);
		again = 1;
	}
	if (!again) return r;
	r.re = HUGE_VAL * (a * c - b * d);
	r.im = HUGE_VAL * (a * d + b * c);
	return r;
}

// c & d are scaled first, so their squares fit
Parts __cxdiv(double a, double b, double c, double d) {
	Parts r;
	double big = fmax(fabs(c), fabs(d));
	int n = 0;
	if (isfinite(big) && big != 0) {
		n = ilogb(big);
		c = scalbn(c, -n);
		d = scalbn(d, -n);
	}
	double den = c * c + d * d;
	r.re = scalbn((a * c + b * d) / den, -n);
	r.im = scalbn((b * c - a * d) / den, -n);
	if (r.re == r.re || r.im == r.im) return r; // not both NaN
	if (den == 0 && (!isnan(a) || !isnan(b))) {
		r.re = copysign(HUGE_VAL, c) * a;
		r.im = copysign(HUGE_VAL, c) * b;
	} else if ((isinf(a) || isinf(b)) && isfinite(c) && isfinite(d)) {
		a = boxed(a);
		b = boxed(b);
		r.re = HUGE_VAL * (a * c + b * d);
		r.im = HUGE_VAL * (b * c - a * d);
	} else if (isinf(big) && isfinite(a) && isfinite(b)) {
		c = boxed(c);
		d = boxed(d);
		r.re = 0 * (a * c + b * d);
		r.im = 0 * (b * c - a * d);
	}
	return r;
}
