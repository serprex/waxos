#ifndef _SYS_TIME_H
#define _SYS_TIME_H
#include <sys/select.h>
int utimes(const char *, const struct timeval [2]);
#endif
