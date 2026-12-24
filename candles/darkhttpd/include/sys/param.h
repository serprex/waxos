// What darkhttpd wants that POSIX doesn't have
#include <errno.h>
#include <string.h>
#include <strings.h>
#include <sys/types.h>
#define PF_INET AF_INET
#define PF_INET6 AF_INET6
#define INADDR_NONE 0xffffffff
typedef unsigned char u_char;

static char *strcasestr(const char *s, const char *what) {
	size_t n = strlen(what);
	for (;; s++) {
		if (!strncasecmp(s, what, n)) return (char *)s;
		if (!*s) return 0;
	}
}
// waxos can't do these, so --chroot & --gid end with an error. Its box is a better chroot
static int chroot(const char *path) { return errno = ENOSYS, -1; }
static int setgroups(size_t n, const gid_t *list) { return errno = ENOSYS, -1; }
