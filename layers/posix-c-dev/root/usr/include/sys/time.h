#ifndef _SYS_TIME_H
#define _SYS_TIME_H
#include <sys/select.h>
#ifdef _XOPEN_SOURCE
int utimes(const char *, const struct timeval [2]);
#endif
#endif
