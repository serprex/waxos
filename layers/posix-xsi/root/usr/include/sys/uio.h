#ifndef _SYS_UIO_H
#define _SYS_UIO_H
#include <sys/__iovec.h>
ssize_t readv(int, const struct iovec *, int), writev(int, const struct iovec *, int);
#endif
