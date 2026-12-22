// Calls that take a path from the dir open at a fd. The host's own take paths from the current dir
#include "wax.h"
#include <fcntl.h>
#include <limits.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

const char *__at(int dir, const char *p, char *b) {
	int n, h = 0, e = !*p ? ENOENT : dir == AT_FDCWD || *p == '/' ? 0 : (h = __fd(dir)) < 0 ? EBADF : __wax_fdpath(h, b, PATH_MAX, &n);
	if (!e && dir != AT_FDCWD && *p != '/') {
		if (n + 1 + strlen(p) < PATH_MAX) {
			b[n] = '/';
			strcpy(b + n + 1, p);
			return b;
		}
		e = ENAMETOOLONG;
	}
	return __ret(e == ERANGE ? ENAMETOOLONG : e) ? NULL : p;
}
#define AT(dir, p, flags) char b[PATH_MAX]; if (fl & ~(flags)) { errno = EINVAL; return -1; } if (!(p = __at(dir, p, b))) return -1

int fstatat(int dir, const char *restrict p, struct stat *restrict s, int fl) {
	AT(dir, p, AT_SYMLINK_NOFOLLOW);
	return fl ? lstat(p, s) : stat(p, s);
}
int fchmodat(int dir, const char *p, mode_t m, int fl) {
	struct stat s;
	AT(dir, p, AT_SYMLINK_NOFOLLOW);
	if (fl) {
		if (lstat(p, &s)) return -1;
		// a symlink has no mode of its own
		if (S_ISLNK(s.st_mode)) { errno = EOPNOTSUPP; return -1; }
	}
	return chmod(p, m);
}
int fchownat(int dir, const char *p, uid_t u, gid_t g, int fl) {
	AT(dir, p, AT_SYMLINK_NOFOLLOW);
	return fl ? lchown(p, u, g) : chown(p, u, g);
}
int faccessat(int dir, const char *p, int m, int fl) {
	AT(dir, p, AT_EACCESS);
	return access(p, m);
}
int mkfifoat(int dir, const char *p, mode_t m) {
	int fl = 0;
	AT(dir, p, 0);
	return mkfifo(p, m);
}
