// Issue 8 took it out
#ifndef _UTIME_H
#define _UTIME_H
#include <fcntl.h>
#include <sys/stat.h>
struct utimbuf { time_t actime, modtime; };
static inline int utime(const char *path, const struct utimbuf *t) {
	return utimensat(AT_FDCWD, path, t ? (struct timespec[]){ { t->actime }, { t->modtime } } : NULL, 0);
}
#endif
