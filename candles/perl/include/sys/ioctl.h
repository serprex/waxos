// Not in POSIX or XSI. Perl calls it for its own ioctl, which fails
#include <errno.h>
#define ioctl(fd, req, arg) ((void)(fd), (void)(req), (void)(arg), errno = ENOSYS, -1)
