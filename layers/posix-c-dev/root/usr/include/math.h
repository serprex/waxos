#ifndef _MATH_H
#define _MATH_H
typedef float float_t;
typedef double double_t;
#define HUGE_VAL ((double)__builtin_inf())
#define HUGE_VALF __builtin_inf()
#define HUGE_VALL ((long double)__builtin_inf())
#define INFINITY __builtin_inf()
#define NAN __builtin_nan()
#define FP_NAN 0
#define FP_INFINITE 1
#define FP_ZERO 2
#define FP_SUBNORMAL 3
#define FP_NORMAL 4
#define FP_ILOGB0 (-2147483647 - 1)
#define FP_ILOGBNAN (-2147483647 - 1)
#define MATH_ERRNO 1
#define MATH_ERREXCEPT 2
#define math_errhandling MATH_ERRNO
int __fpclass(double), __fpclassf(float);
#define fpclassify(x) (sizeof(x) == 4 ? __fpclassf(x) : __fpclass(x))
#define isfinite(x) (fpclassify(x) > 1)
#define isinf(x) (fpclassify(x) == FP_INFINITE)
#define isnan(x) (fpclassify(x) == FP_NAN)
#define isnormal(x) (fpclassify(x) == FP_NORMAL)
#define signbit(x) ((int)(__asm__(unsigned long long, "i64.reinterpret_f64", (double)(x)) >> 63))
#define isgreater(x, y) ((x) > (y))
#define isgreaterequal(x, y) ((x) >= (y))
#define isless(x, y) ((x) < (y))
#define islessequal(x, y) ((x) <= (y))
#define islessgreater(x, y) ((x) < (y) || (x) > (y))
#define isunordered(x, y) (isnan(x) || isnan(y))
#define __M1(n) double n(double); float n##f(float); long double n##l(long double);
#define __M2(n) double n(double, double); float n##f(float, float); long double n##l(long double, long double);
__M1(acos) __M1(asin) __M1(atan) __M1(cos) __M1(sin) __M1(tan) __M1(acosh) __M1(asinh) __M1(atanh) __M1(cosh) __M1(sinh) __M1(tanh)
__M1(exp) __M1(exp2) __M1(expm1) __M1(log) __M1(log10) __M1(log1p) __M1(log2) __M1(logb) __M1(cbrt) __M1(fabs) __M1(sqrt)
__M1(erf) __M1(erfc) __M1(lgamma) __M1(tgamma) __M1(ceil) __M1(floor) __M1(nearbyint) __M1(rint) __M1(round) __M1(trunc)
__M2(atan2) __M2(hypot) __M2(pow) __M2(fmod) __M2(remainder) __M2(copysign) __M2(nextafter) __M2(fdim) __M2(fmax) __M2(fmin)
#undef __M1
#undef __M2
double nexttoward(double, long double);
float nexttowardf(float, long double);
long double nexttowardl(long double, long double);
double frexp(double, int *), ldexp(double, int), modf(double, double *), scalbn(double, int), scalbln(double, long);
float frexpf(float, int *), ldexpf(float, int), modff(float, float *), scalbnf(float, int), scalblnf(float, long);
long double frexpl(long double, int *), ldexpl(long double, int), modfl(long double, long double *), scalbnl(long double, int), scalblnl(long double, long);
double remquo(double, double, int *), fma(double, double, double), nan(const char *);
float remquof(float, float, int *), fmaf(float, float, float), nanf(const char *);
long double remquol(long double, long double, int *), fmal(long double, long double, long double), nanl(const char *);
int ilogb(double), ilogbf(float), ilogbl(long double);
long lrint(double), lrintf(float), lrintl(long double), lround(double), lroundf(float), lroundl(long double);
long long llrint(double), llrintf(float), llrintl(long double), llround(double), llroundf(float), llroundl(long double);
extern int signgam;
#define M_E 2.7182818284590452354
#define M_LOG2E 1.4426950408889634074
#define M_LOG10E 0.43429448190325182765
#define M_LN2 0.69314718055994530942
#define M_LN10 2.30258509299404568402
#define M_PI 3.14159265358979323846
#define M_PI_2 1.57079632679489661923
#define M_PI_4 0.78539816339744830962
#define M_1_PI 0.31830988618379067154
#define M_2_PI 0.63661977236758134308
#define M_2_SQRTPI 1.12837916709551257390
#define M_SQRT2 1.41421356237309504880
#define M_SQRT1_2 0.70710678118654752440
#ifdef _XOPEN_SOURCE
double j0(double), j1(double), jn(int, double), y0(double), y1(double), yn(int, double);
#endif
#endif
