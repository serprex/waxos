// Bessel functions. Below 25 they come from recurrence, run down from an order so high that J is 0 there,
// & above from the series for large x. The error is a few 1e-16, or that much of the value when it's over 1;
// close to where a function crosses 0 fewer digits are right
#include <errno.h>
#include <math.h>
#include <stdlib.h>

#define EULER 0.57721566490153286061
#define SQRTPI 1.7724538509055160273
enum { BIG = 25 };

// J of n for x > 0, & with y Y of 0 & 1 too. For x under BIG, or n over x
static double down(int n, double x, double *y) {
	double top = n > x ? n : x, a = 0, b = 1e-300, sum = 0, y0 = 0, y1 = 0, j0, j1 = 0, r = 0;
	int m = (int)(top + 20 + 6 * sqrt(top)) | 1;
	// b is J of k & a the one above, both times something we only know at the end: J0 + 2 J2 + 2 J4 .. is 1
	for (int k = m; ; k--) {
		if (k == n) r = b;
		if (k == 1) j1 = b;
		if (!k) break;
		if (k % 2) { if (k > 1) y1 += (k / 2 % 2 ? -1 : 1) * b * k / (k / 2 * (k / 2 + 1.0)); }
		else { sum += 2 * b; y0 += (k / 2 % 2 ? -1 : 1) * b / (k / 2); }
		double t = 2 * k / x * b - a;
		a = b;
		b = t;
		if (fabs(b) > 1e200) {
			a *= 1e-200; b *= 1e-200; sum *= 1e-200; y0 *= 1e-200; y1 *= 1e-200; r *= 1e-200;
		}
	}
	j0 = b;
	sum += j0;
	if (y) {
		double l = log(x / 2) + EULER;
		y[0] = M_2_PI * (l * j0 - 2 * y0) / sum;
		y[1] = M_2_PI * ((l - 1) * j1 - y1 - j0 / x) / sum;
	}
	return r / sum;
}
// J or Y of n, 0 or 1, for large x
static double large(int n, double x, int y) {
	double p = 1, q = 0, t = 1, m = 4 * n;
	for (int k = 1; k < 60; k++) {
		double f = (m - (2 * k - 1.0) * (2 * k - 1)) / (k * 8 * x);
		// it gets smaller, & then larger again
		if (fabs(f) >= 1 || fabs(t) < 1e-18) break;
		t *= f;
		double v = k & 2 ? -t : t;
		if (k & 1) q += v;
		else p += v;
	}
	// sin & cos of x - pi / 4, or of x - 3 pi / 4
	double s = sin(x), c = cos(x), u = n ? s - c : s + c, w = n ? -s - c : s - c;
	return (y ? w * p + u * q : u * p - w * q) / (SQRTPI * sqrt(x));
}
static double j(int n, double x) {
	double a = fabs(x);
	if (isnan(x)) return x;
	if (isinf(x)) return 0;
	if (!a) return !n;
	a = a < BIG ? a < 1e-9 ? n ? a / 2 : 1 : down(n, a, NULL) : large(n, a, 0);
	return n && x < 0 ? -a : a;
}
double j0(double x) { return j(0, x); }
double j1(double x) { return j(1, x); }
double jn(int n, double x) {
	double a = fabs(x), r;
	int neg = 0;
	if (isnan(x)) return x;
	if (n < 0) { n = -n; neg = n & 1; }
	if (x < 0) neg ^= n & 1;
	if (n < 2) r = j(n, a);
	else if (!a || isinf(a)) r = 0;
	else if (n <= a && a >= BIG) {
		double p = j0(a), t;
		r = j1(a);
		for (int k = 1; k < n; k++) { t = 2.0 * k / a * r - p; p = r; r = t; }
	} else {
		// about how small it is
		double l = n * log(a / 2) - lgamma(n + 1.0);
		if (n > a && l < -750) { errno = ERANGE; r = 0; }
		else if (a < 1e-3) r = pow(a / 2, n) / tgamma(n + 1.0) * (1 - a * a / 4 / (n + 1.0));
		else r = down(n, a, NULL);
	}
	return neg ? -r : r;
}

// Y of 0 & 1. Gives 0 if it's done, with *r the result
static int odd(double x, double *r) {
	if (isnan(x)) *r = x;
	else if (x < 0) { errno = EDOM; *r = NAN; }
	else if (!x) { errno = ERANGE; *r = -HUGE_VAL; }
	else if (isinf(x)) *r = 0;
	else return 1;
	return 0;
}
static void both(double x, double *y) {
	if (x >= BIG) { y[0] = large(0, x, 1); y[1] = large(1, x, 1); }
	else if (x < 1e-9) { y[0] = M_2_PI * (log(x / 2) + EULER); y[1] = -M_2_PI / x; }
	else down(0, x, y);
	if (isinf(y[1])) errno = ERANGE;
}
double y0(double x) { double y[2]; if (odd(x, y)) both(x, y); return y[0]; }
double y1(double x) { double y[2]; if (!odd(x, y)) return y[0]; both(x, y); return y[1]; }
double yn(int n, double x) {
	double y[2];
	int neg = 0;
	if (n < 0) { n = -n; neg = n & 1; }
	if (!odd(x, y)) return neg && !isnan(y[0]) ? -y[0] : y[0];
	both(x, y);
	if (!n) return y[0];
	for (int k = 1; k < n && !isinf(y[1]); k++) {
		double t = 2.0 * k / x * y[1] - y[0];
		y[0] = y[1];
		y[1] = t;
	}
	if (isinf(y[1])) { errno = ERANGE; y[1] = -HUGE_VAL; }
	return neg ? -y[1] : y[1];
}
