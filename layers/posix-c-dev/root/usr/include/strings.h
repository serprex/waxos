#ifndef _STRINGS_H
#define _STRINGS_H
#include <stddef.h>
typedef struct __locale *locale_t;
int ffs(int), ffsl(long), ffsll(long long);
int strcasecmp(const char *, const char *);
int strncasecmp(const char *, const char *, size_t);
int strcasecmp_l(const char *, const char *, locale_t);
int strncasecmp_l(const char *, const char *, size_t, locale_t);
#endif
