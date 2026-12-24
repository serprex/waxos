#ifndef _SYS___IOVEC_H
#define _SYS___IOVEC_H
// for <sys/socket.h>, & XSI's <sys/uio.h>
#include <sys/types.h>
struct iovec { void *iov_base; size_t iov_len; };
#endif
