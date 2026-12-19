#ifndef _FENV_H
#define _FENV_H
typedef int fenv_t, fexcept_t;
#define FE_TONEAREST 0
#define FE_ALL_EXCEPT 0
#define FE_DFL_ENV ((const fenv_t *)0)
int feclearexcept(int), fegetexceptflag(fexcept_t *, int), feraiseexcept(int), fesetexceptflag(const fexcept_t *, int), fetestexcept(int);
int fegetround(void), fesetround(int), fegetenv(fenv_t *), feholdexcept(fenv_t *), fesetenv(const fenv_t *), feupdateenv(const fenv_t *);
#endif
