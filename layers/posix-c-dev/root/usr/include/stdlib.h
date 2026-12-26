#ifndef _STDLIB_H
#define _STDLIB_H
#include <stddef.h>
typedef struct { int quot, rem; } div_t;
typedef struct { long quot, rem; } ldiv_t;
typedef struct { long long quot, rem; } lldiv_t;
#define EXIT_SUCCESS 0
#define EXIT_FAILURE 1
#define RAND_MAX 2147483647
int __mbmax(void);
#define MB_CUR_MAX ((size_t)__mbmax())
double atof(const char *);
int atoi(const char *);
long atol(const char *);
long long atoll(const char *);
double strtod(const char *restrict, char **restrict);
float strtof(const char *restrict, char **restrict);
long double strtold(const char *restrict, char **restrict);
long strtol(const char *restrict, char **restrict, int);
long long strtoll(const char *restrict, char **restrict, int);
unsigned long strtoul(const char *restrict, char **restrict, int);
unsigned long long strtoull(const char *restrict, char **restrict, int);
int rand(void);
void srand(unsigned);
long random(void);
void srandom(unsigned);
void *aligned_alloc(size_t, size_t);
int posix_memalign(void **, size_t, size_t);
void *calloc(size_t, size_t);
void free(void *);
void *malloc(size_t);
void *realloc(void *, size_t);
void *reallocarray(void *, size_t, size_t);
_Noreturn void abort(void);
int atexit(void (*)(void));
int at_quick_exit(void (*)(void));
_Noreturn void exit(int);
_Noreturn void _Exit(int);
_Noreturn void quick_exit(int);
char *getenv(const char *), *secure_getenv(const char *);
int setenv(const char *, const char *, int);
int unsetenv(const char *);
int putenv(char *);
int system(const char *);
void *bsearch(const void *, const void *, size_t, size_t, int (*)(const void *, const void *));
void qsort(void *, size_t, size_t, int (*)(const void *, const void *));
void qsort_r(void *, size_t, size_t, int (*)(const void *, const void *, void *), void *);
int abs(int);
long labs(long);
long long llabs(long long);
div_t div(int, int);
ldiv_t ldiv(long, long);
lldiv_t lldiv(long long, long long);
int mblen(const char *, size_t);
int mbtowc(wchar_t *restrict, const char *restrict, size_t);
int wctomb(char *, wchar_t);
size_t mbstowcs(wchar_t *restrict, const char *restrict, size_t);
size_t wcstombs(char *restrict, const wchar_t *restrict, size_t);
int mkstemp(char *), mkostemp(char *, int);
char *mkdtemp(char *);
char *realpath(const char *restrict, char *restrict);
int getsubopt(char **, char *const *, char **);
#ifdef _XOPEN_SOURCE
long a64l(const char *);
char *l64a(long);
double drand48(void), erand48(unsigned short *);
long lrand48(void), nrand48(unsigned short *), mrand48(void), jrand48(unsigned short *);
void srand48(long), lcong48(unsigned short *);
unsigned short *seed48(unsigned short *);
char *initstate(unsigned, char *, size_t), *setstate(char *);
int posix_openpt(int), grantpt(int), unlockpt(int), ptsname_r(int, char *, size_t);
char *ptsname(int);
#endif
#endif
