// The small ones: calls to the system, mostly
#include "../../posix-c-dev/libc/wax.h"
#include "../../posix-c-dev/libc/dir.h"
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/ipc.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/uio.h>

// Numbers in base 64, the lowest digit first
long a64l(const char *s) {
	unsigned v = 0;
	for (int i = 0; i < 6 && s[i]; i++) {
		int c = s[i];
		v |= (unsigned)(c >= 'a' ? c - 'a' + 38 : c >= 'A' ? c - 'A' + 12 : c - '.') << i * 6;
	}
	return v;
}
char *l64a(long n) {
	static char b[7];
	unsigned v = n;
	int i = 0;
	for (; v; v >>= 6) b[i++] = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"[v & 63];
	b[i] = 0;
	return b;
}
void swab(const void *restrict from, void *restrict to, ssize_t n) {
	const char *a = from;
	char *b = to;
	for (; n > 1; n -= 2, a += 2, b += 2) { b[0] = a[1]; b[1] = a[0]; }
}

// a place is an entry's number
long telldir(DIR *d) { return d->next; }
void seekdir(DIR *d, long at) { rewinddir(d); d->next = at; }

key_t ftok(const char *p, int id) {
	struct stat s;
	if (stat(p, &s)) return -1;
	return (id & 255u) << 24 | (s.st_dev & 255) << 16 | (s.st_ino & 0xffff);
}
// An iovec is what the host wants
static int bad(const struct iovec *v, int n) {
	size_t all = 0;
	if (n > 0 && n <= IOV_MAX) {
		for (int i = 0; i < n; i++) if ((all += v[i].iov_len) > SSIZE_MAX || v[i].iov_len > SSIZE_MAX) n = 0;
		if (n) return 0;
	}
	return 1;
}
ssize_t readv(int fd, const struct iovec *v, int n) {
	int r;
	return __ret(bad(v, n) ? EINVAL : __rw(fd, (const Iovec *)v, n, &r, 0, 1)) ? -1 : r;
}
ssize_t writev(int fd, const struct iovec *v, int n) {
	int r;
	return __ret(bad(v, n) ? EINVAL : __rw(fd, (const Iovec *)v, n, &r, 1, 1)) ? -1 : r;
}
// does nothing yet. What changed is written some seconds later anyway, & fsync does it at once
void sync(void) {}
int mknod(const char *p, mode_t m, dev_t d) {
	(void)d;
	if ((m & S_IFMT) == S_IFIFO) return mkfifo(p, m & 07777);
	// there's no way to make the others
	errno = EINVAL;
	return -1;
}
int mknodat(int dir, const char *p, mode_t m, dev_t d) {
	char b[PATH_MAX];
	return (p = __at(dir, p, b)) ? mknod(p, m, d) : -1;
}
int lockf(int fd, int how, off_t n) {
	struct flock l = { how == F_ULOCK ? F_UNLCK : F_WRLCK, SEEK_CUR, 0, n };
	if (how < F_ULOCK || how > F_TEST) { errno = EINVAL; return -1; }
	if (how != F_TEST) return fcntl(fd, how == F_LOCK ? F_SETLKW : F_SETLK, &l);
	if (fcntl(fd, F_GETLK, &l)) return -1;
	return __ret(l.l_type == F_UNLCK ? 0 : EAGAIN);
}
int killpg(pid_t g, int s) {
	if (g <= 1) { errno = EINVAL; return -1; }
	return kill(-g, s);
}
int getrusage(int who, struct rusage *u) {
	unsigned long long v[4], *t = v;
	if (who == RUSAGE_CHILDREN) t = v + 2;
	else if (who != RUSAGE_SELF) { errno = EINVAL; return -1; }
	if (__ret(__wax_times(v))) return -1;
	*u = (struct rusage){ { t[0] / 1000000000, t[0] % 1000000000 / 1000 }, { t[1] / 1000000000, t[1] % 1000000000 / 1000 } };
	return 0;
}
// PRIO_ are the system's numbers, as op_nice in layers/os/os.wa has them. -1 can be a nice value too
static int niced(int which, id_t who, int how, int v) {
	int n;
	return __ret(__wax_nice(which, who, how, v, &n)) ? -1 : n;
}
int getpriority(int which, id_t who) { return niced(which, who, 0, 0); }
int setpriority(int which, id_t who, int v) {
	int n;
	return __ret(__wax_nice(which, who, 1, v, &n));
}
int nice(int v) { return niced(PRIO_PROCESS, 0, 2, v); }
int utimes(const char *p, const struct timeval t[2]) {
	struct timespec n[2];
	for (int i = 0; t && i < 2; i++) {
		if (t[i].tv_usec < 0 || t[i].tv_usec > 999999) { errno = EINVAL; return -1; }
		n[i] = (struct timespec){ t[i].tv_sec, t[i].tv_usec * 1000 };
	}
	return utimensat(AT_FDCWD, p, t ? n : 0, 0);
}
long gethostid(void) { return 0x7761786f; }
// there's only root
int getresuid(uid_t *restrict a, uid_t *restrict b, uid_t *restrict c) { *a = *b = *c = 0; return 0; }
int getresgid(gid_t *restrict a, gid_t *restrict b, gid_t *restrict c) { *a = *b = *c = 0; return 0; }
// -1 leaves one as it is
static int stays(uid_t a, uid_t b, uid_t c) { return __ret((a && a != (uid_t)-1) || (b && b != (uid_t)-1) || (c && c != (uid_t)-1) ? EINVAL : 0); }
int setreuid(uid_t a, uid_t b) { return stays(a, b, 0); }
int setregid(gid_t a, gid_t b) { return stays(a, b, 0); }
int setresuid(uid_t a, uid_t b, uid_t c) { return stays(a, b, c); }
int setresgid(gid_t a, gid_t b, gid_t c) { return stays(a, b, c); }

// Ptys: the system makes the other end with the master, & it can be opened at once
int posix_openpt(int fl) {
	int h[2], fd;
	if (fl & ~(O_RDWR | O_NOCTTY | O_CLOEXEC | O_CLOFORK) || (fl & O_ACCMODE) != O_RDWR) { errno = EINVAL; return -1; }
	__cwd();	// so it knows which fds we were given
	if (__ret(__wax_pty(0, h))) return -1;
	if ((fd = __newfd(h[0], 0, fl & ~O_NOCTTY)) < 0) __wasi_fd_close(h[0]);
	return fd;
}
// its number. A slave has one too, but only a master isn't a terminal itself
static int number(int fd) {
	int h = __fd(fd), i[3];
	if (h < 0) { errno = EBADF; return -1; }
	if (__ret(__wax_ttyinfo(h, i))) return -1;
	if (isatty(fd)) { errno = EINVAL; return -1; }
	return i[0] - 1;
}
int grantpt(int fd) { return number(fd) < 0 ? -1 : 0; }
int unlockpt(int fd) { return grantpt(fd); }
int ptsname_r(int fd, char *b, size_t n) {
	char p[16];
	int k = number(fd);
	if (k < 0) return errno;
	snprintf(p, sizeof p, "/dev/pts/%d", k);
	return strlcpy(b, p, n) >= n ? ERANGE : 0;
}
char *ptsname(int fd) {
	static char b[16];
	int e = ptsname_r(fd, b, sizeof b);
	return e ? errno = e, NULL : b;
}
