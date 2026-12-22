#ifndef _WCHAR_H
#define _WCHAR_H
#include <stdio.h>
#include <stdint.h>
typedef unsigned wint_t;
typedef struct { unsigned need, got; } mbstate_t;
typedef struct __locale *locale_t;
struct tm;
#define WEOF 0xffffffffU
wint_t btowc(int);
int wctob(wint_t);
int mbsinit(const mbstate_t *);
size_t mbrlen(const char *restrict, size_t, mbstate_t *restrict);
size_t mbrtowc(wchar_t *restrict, const char *restrict, size_t, mbstate_t *restrict);
size_t wcrtomb(char *restrict, wchar_t, mbstate_t *restrict);
size_t mbsrtowcs(wchar_t *restrict, const char **restrict, size_t, mbstate_t *restrict);
size_t wcsrtombs(char *restrict, const wchar_t **restrict, size_t, mbstate_t *restrict);
wint_t fgetwc(FILE *), getwc(FILE *), getwchar(void), fputwc(wchar_t, FILE *), putwc(wchar_t, FILE *), putwchar(wchar_t), ungetwc(wint_t, FILE *);
wchar_t *fgetws(wchar_t *restrict, int, FILE *restrict);
int fputws(const wchar_t *restrict, FILE *restrict);
int fwide(FILE *, int);
int fwprintf(FILE *restrict, const wchar_t *restrict, ...), wprintf(const wchar_t *restrict, ...), swprintf(wchar_t *restrict, size_t, const wchar_t *restrict, ...);
int vfwprintf(FILE *restrict, const wchar_t *restrict, va_list), vwprintf(const wchar_t *restrict, va_list), vswprintf(wchar_t *restrict, size_t, const wchar_t *restrict, va_list);
int fwscanf(FILE *restrict, const wchar_t *restrict, ...), wscanf(const wchar_t *restrict, ...), swscanf(const wchar_t *restrict, const wchar_t *restrict, ...);
int vfwscanf(FILE *restrict, const wchar_t *restrict, va_list), vwscanf(const wchar_t *restrict, va_list), vswscanf(const wchar_t *restrict, const wchar_t *restrict, va_list);
size_t wcslen(const wchar_t *), wcsnlen(const wchar_t *, size_t), wcsspn(const wchar_t *, const wchar_t *), wcscspn(const wchar_t *, const wchar_t *);
size_t wcsxfrm(wchar_t *restrict, const wchar_t *restrict, size_t);
wchar_t *wcscpy(wchar_t *restrict, const wchar_t *restrict), *wcsncpy(wchar_t *restrict, const wchar_t *restrict, size_t);
wchar_t *wcscat(wchar_t *restrict, const wchar_t *restrict), *wcsncat(wchar_t *restrict, const wchar_t *restrict, size_t);
wchar_t *wcschr(const wchar_t *, wchar_t), *wcsrchr(const wchar_t *, wchar_t), *wcspbrk(const wchar_t *, const wchar_t *), *wcsstr(const wchar_t *, const wchar_t *);
wchar_t *wcstok(wchar_t *restrict, const wchar_t *restrict, wchar_t **restrict), *wcsdup(const wchar_t *);
int wcscmp(const wchar_t *, const wchar_t *), wcsncmp(const wchar_t *, const wchar_t *, size_t), wcscoll(const wchar_t *, const wchar_t *);
wchar_t *wmemchr(const wchar_t *, wchar_t, size_t), *wmemcpy(wchar_t *restrict, const wchar_t *restrict, size_t), *wmemmove(wchar_t *, const wchar_t *, size_t), *wmemset(wchar_t *, wchar_t, size_t);
int wmemcmp(const wchar_t *, const wchar_t *, size_t);
double wcstod(const wchar_t *restrict, wchar_t **restrict);
float wcstof(const wchar_t *restrict, wchar_t **restrict);
long double wcstold(const wchar_t *restrict, wchar_t **restrict);
long wcstol(const wchar_t *restrict, wchar_t **restrict, int);
long long wcstoll(const wchar_t *restrict, wchar_t **restrict, int);
unsigned long wcstoul(const wchar_t *restrict, wchar_t **restrict, int);
unsigned long long wcstoull(const wchar_t *restrict, wchar_t **restrict, int);
size_t wcsftime(wchar_t *restrict, size_t, const wchar_t *restrict, const struct tm *restrict);
int wcscasecmp(const wchar_t *, const wchar_t *), wcsncasecmp(const wchar_t *, const wchar_t *, size_t);
int wcscasecmp_l(const wchar_t *, const wchar_t *, locale_t), wcsncasecmp_l(const wchar_t *, const wchar_t *, size_t, locale_t);
int wcscoll_l(const wchar_t *, const wchar_t *, locale_t);
size_t wcsxfrm_l(wchar_t *restrict, const wchar_t *restrict, size_t, locale_t);
wchar_t *wcpcpy(wchar_t *restrict, const wchar_t *restrict), *wcpncpy(wchar_t *restrict, const wchar_t *restrict, size_t);
size_t wcslcpy(wchar_t *restrict, const wchar_t *restrict, size_t), wcslcat(wchar_t *restrict, const wchar_t *restrict, size_t);
size_t mbsnrtowcs(wchar_t *restrict, const char **restrict, size_t, size_t, mbstate_t *restrict);
size_t wcsnrtombs(char *restrict, const wchar_t **restrict, size_t, size_t, mbstate_t *restrict);
FILE *open_wmemstream(wchar_t **, size_t *);
#ifdef _XOPEN_SOURCE
int wcwidth(wchar_t), wcswidth(const wchar_t *, size_t);
#endif
#endif
