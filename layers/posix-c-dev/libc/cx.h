// Complex * & /, for c17's constants & for programs. When the plain formula gives NaN for something infinite, it's put right
#include <math.h>

static double boxed(double x) { return copysign(isinf(x) ? 1 : 0, x); }
static double zeroed(double x) { return isnan(x) ? copysign(0, x) : x; }

static void cxmul(double a, double b, double c, double d, double *r) {
	double ac = a * c, bd = b * d, ad = a * d, bc = b * c;
	r[0] = ac - bd;
	r[1] = ad + bc;
	if (!isnan(r[0]) || !isnan(r[1])) return;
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
	if (!again) return;
	r[0] = HUGE_VAL * (a * c - b * d);
	r[1] = HUGE_VAL * (a * d + b * c);
}

// c & d are scaled first, so their squares fit
static void cxdiv(double a, double b, double c, double d, double *r) {
	double big = fmax(fabs(c), fabs(d));
	int n = 0;
	if (isfinite(big) && big != 0) {
		n = ilogb(big);
		c = scalbn(c, -n);
		d = scalbn(d, -n);
	}
	double den = c * c + d * d;
	r[0] = scalbn((a * c + b * d) / den, -n);
	r[1] = scalbn((b * c - a * d) / den, -n);
	if (!isnan(r[0]) || !isnan(r[1])) return;
	if (den == 0 && (!isnan(a) || !isnan(b))) {
		r[0] = copysign(HUGE_VAL, c) * a;
		r[1] = copysign(HUGE_VAL, c) * b;
	} else if ((isinf(a) || isinf(b)) && isfinite(c) && isfinite(d)) {
		a = boxed(a);
		b = boxed(b);
		r[0] = HUGE_VAL * (a * c + b * d);
		r[1] = HUGE_VAL * (b * c - a * d);
	} else if (isinf(big) && isfinite(a) && isfinite(b)) {
		c = boxed(c);
		d = boxed(d);
		r[0] = 0 * (a * c + b * d);
		r[1] = 0 * (b * c - a * d);
	}
}
