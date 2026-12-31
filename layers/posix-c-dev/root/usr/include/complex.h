#ifndef _COMPLEX_H
#define _COMPLEX_H
#define complex _Complex
#define _Complex_I ((const float _Complex)__builtin_complex(0.0f, 1.0f))
#define I _Complex_I
#define CMPLX(x, y) __builtin_complex((double)(x), (double)(y))
#define CMPLXF(x, y) __builtin_complex((float)(x), (float)(y))
#define CMPLXL(x, y) __builtin_complex((long double)(x), (long double)(y))
#define __R(n) double n(double _Complex); float n##f(float _Complex); long double n##l(long double _Complex);
#define __C(n) double _Complex n(double _Complex); float _Complex n##f(float _Complex); long double _Complex n##l(long double _Complex);
__R(cabs) __R(carg) __R(cimag) __R(creal)
__C(cacos) __C(cacosh) __C(casin) __C(casinh) __C(catan) __C(catanh) __C(ccos) __C(ccosh) __C(cexp)
__C(clog) __C(conj) __C(cproj) __C(csin) __C(csinh) __C(csqrt) __C(ctan) __C(ctanh)
#undef __R
#undef __C
double _Complex cpow(double _Complex, double _Complex);
float _Complex cpowf(float _Complex, float _Complex);
long double _Complex cpowl(long double _Complex, long double _Complex);
#endif
