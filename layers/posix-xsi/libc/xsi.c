// The small ones: calls to the system, mostly
#include "../../posix-c-dev/libc/wax.h"
#include <limits.h>
#include <signal.h>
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
	errno = EINVAL;
	return 1;
}
ssize_t readv(int fd, const struct iovec *v, int n) {
	int h = __fd(fd), r;
	if (h < 0) { errno = EBADF; return -1; }
	return bad(v, n) || __ret(__wasi_fd_read(h, (const Iovec *)v, n, &r)) ? -1 : r;
}
ssize_t writev(int fd, const struct iovec *v, int n) {
	int h = __fd(fd), r;
	if (h < 0) { errno = EBADF; return -1; }
	return bad(v, n) || __ret(__wasi_fd_write(h, (const Iovec *)v, n, &r)) ? -1 : r;
}
// files are in memory, so there's nothing to write
void sync(void) {}
int mknod(const char *p, mode_t m, dev_t d) {
	(void)d;
	if ((m & S_IFMT) == S_IFIFO) return mkfifo(p, m & 07777);
	// there's no way to make the others
	errno = EINVAL;
	return -1;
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
long gethostid(void) { return 0x7761786f; }
// there's only root
int getresuid(uid_t *restrict a, uid_t *restrict b, uid_t *restrict c) { *a = *b = *c = 0; return 0; }
int getresgid(gid_t *restrict a, gid_t *restrict b, gid_t *restrict c) { *a = *b = *c = 0; return 0; }
