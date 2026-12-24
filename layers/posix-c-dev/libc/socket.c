// Sockets, see os/sock.wa. Addresses are as the host has them
#include "wax.h"
#include <fcntl.h>
#include <limits.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#define FD(h, fd) int h = __fd(fd); if (h < 0) { errno = EBADF; return -1; }
enum { FLAGS = SOCK_CLOEXEC | SOCK_CLOFORK };

// ours for a new socket of the host's
static int opened(int h, int fl) {
	__dirat[h] = 0;
	int fd = __newfd(h, 0, O_RDWR | (fl & FLAGS));
	if (fd < 0) __wasi_fd_close(h);
	return fd;
}
int socket(int family, int type, int proto) {
	int h;
	// it has to know which fds we were given before there's a new one
	__cwd();
	return __ret(__wax_sock(family, type & ~FLAGS, proto, &h)) ? -1 : opened(h, type);
}
int socketpair(int family, int type, int proto, int *v) {
	int h[2];
	__cwd();
	if (__ret(__wax_sockpair(family, type & ~FLAGS, proto, h))) return -1;
	int a = opened(h[0], type);
	if (a < 0) { __wasi_fd_close(h[1]); return -1; }
	int b = opened(h[1], type);
	if (b < 0) { int e = errno; close(a); errno = e; return -1; }
	v[0] = a;
	v[1] = b;
	return 0;
}
// These can wait a moment for what's outside. Handlers can run meanwhile, but that doesn't end it
#define SURE(e, call) do { e = call; if (__came) __came(e, 1); } while (e == EINTR)
int bind(int fd, const struct sockaddr *a, socklen_t n) { FD(h, fd); int e; SURE(e, __wax_bind(h, a, n)); return __ret(e); }
int listen(int fd, int n) { FD(h, fd); int e; SURE(e, __wax_listen(h, n)); return __ret(e); }
int connect(int fd, const struct sockaddr *a, socklen_t n) {
	FD(h, fd);
	int e, again = 0;
	// a handler can run while it waits, & meanwhile it gets connected
	do {
		e = __wax_connect(h, a, n);
		if (e == EISCONN && again) e = 0;
		again = 1;
	} while (__came && __came(e, 1));
	return __ret(e);
}
// Gives what has n bytes to who has room for *an of it, & how long it is
static void give(const void *from, int n, void *a, socklen_t *an) {
	if (!a || !an) return;
	memcpy(a, from, (int)*an < n ? (int)*an : n);
	*an = n;
}
int accept4(int fd, struct sockaddr *restrict a, socklen_t *restrict an, int fl) {
	FD(h, fd);
	int e, r[2];
	struct sockaddr_storage s;
	if (fl & ~(FLAGS | SOCK_NONBLOCK)) { errno = EINVAL; return -1; }
	WAIT(e, 1, __wax_accept(h, fl & SOCK_NONBLOCK, r, &s));
	if (e) return __ret(e);
	if ((fd = opened(r[0], fl)) >= 0) give(&s, r[1], a, an);
	return fd;
}
int accept(int fd, struct sockaddr *restrict a, socklen_t *restrict an) { return accept4(fd, a, an, 0); }
int shutdown(int fd, int how) { FD(h, fd); return __ret(__wax_shutdown(h, how)); }
static int name(int fd, int its, void *a, socklen_t *an) {
	FD(h, fd);
	int n;
	struct sockaddr_storage s;
	if (__ret(__wax_sockname(h, its, &n, &s))) return -1;
	give(&s, n, a, an);
	return 0;
}
int getsockname(int fd, struct sockaddr *restrict a, socklen_t *restrict an) { return name(fd, 0, a, an); }
int getpeername(int fd, struct sockaddr *restrict a, socklen_t *restrict an) { return name(fd, 1, a, an); }

// the host's number for an option, see OPT_ in os/sock.wa
#define OPT(level, o) ((level) << 16 | (o))
static int isopt(int level, int o) {
	if (level >= 0 && level < 256 && o >= 0 && o < 65536) return 1;
	errno = ENOPROTOOPT;
	return 0;
}
static int istime(int o) { return o == OPT(SOL_SOCKET, SO_RCVTIMEO) || o == OPT(SOL_SOCKET, SO_SNDTIMEO); }
int getsockopt(int fd, int level, int o, void *restrict p, socklen_t *restrict n) {
	FD(h, fd);
	int v[2];
	if (!isopt(level, o) || __ret(__wax_sockget(h, o = OPT(level, o), v))) return -1;
	struct timeval t = { v[0], v[1] };
	if (istime(o)) give(&t, sizeof t, p, n);
	else give(v, o == OPT(SOL_SOCKET, SO_LINGER) ? 8 : 4, p, n);
	return 0;
}
int setsockopt(int fd, int level, int o, const void *p, socklen_t n) {
	FD(h, fd);
	int v[2] = {0};
	if (!isopt(level, o)) return -1;
	o = OPT(level, o);
	if (istime(o)) {
		struct timeval t;
		if (n < sizeof t) { errno = EINVAL; return -1; }
		memcpy(&t, p, sizeof t);
		if (t.tv_sec < 0 || t.tv_usec < 0 || t.tv_usec > 999999) { errno = EDOM; return -1; }
		v[0] = t.tv_sec > INT_MAX ? INT_MAX : t.tv_sec;
		v[1] = t.tv_usec;
	} else {
		socklen_t want = o == OPT(SOL_SOCKET, SO_LINGER) ? 8 : 4;
		if (n < want) { errno = EINVAL; return -1; }
		memcpy(v, p, want);
	}
	return __ret(__wax_sockset(h, o, v[0], v[1]));
}
// there's no out-of-band data
int sockatmark(int fd) {
	int v;
	socklen_t n = sizeof v;
	if (!getsockopt(fd, SOL_SOCKET, SO_TYPE, &v, &n)) return 0;
	if (errno == ENOTSOCK) errno = ENOTTY;
	return -1;
}

static ssize_t put(int fd, const Iovec *v, int n, int fl, const void *a, int an) {
	FD(h, fd);
	int e, r;
	WAIT(e, 1, __wax_send(h, v, n, fl & ~MSG_NOSIGNAL, a, a ? an : -1, &r));
	if (e == EPIPE && !(fl & MSG_NOSIGNAL)) __piped(h);
	return __ret(e) ? -1 : r;
}
// r: how many bytes, MSG_TRUNC, & how long the address is
static ssize_t get(int fd, const Iovec *v, int n, int fl, struct sockaddr_storage *a, int *r) {
	FD(h, fd);
	int e;
	WAIT(e, 1, __wax_recv(h, v, n, fl, a, r));
	return __ret(e) ? -1 : r[0];
}
ssize_t sendto(int fd, const void *b, size_t n, int fl, const struct sockaddr *a, socklen_t an) { Iovec v = { b, n }; return put(fd, &v, 1, fl, a, an); }
ssize_t send(int fd, const void *b, size_t n, int fl) { return sendto(fd, b, n, fl, NULL, 0); }
ssize_t recvfrom(int fd, void *restrict b, size_t n, int fl, struct sockaddr *restrict a, socklen_t *restrict an) {
	Iovec v = { b, n };
	int r[3];
	struct sockaddr_storage s;
	if (get(fd, &v, 1, fl, &s, r) < 0) return -1;
	give(&s, r[2], a, an);
	return r[0];
}
ssize_t recv(int fd, void *b, size_t n, int fl) { return recvfrom(fd, b, n, fl, NULL, NULL); }
// open files can't be sent yet
ssize_t sendmsg(int fd, const struct msghdr *m, int fl) {
	if (m->msg_iovlen < 0 || m->msg_iovlen > IOV_MAX) { errno = EMSGSIZE; return -1; }
	if (m->msg_control && m->msg_controllen) { errno = EOPNOTSUPP; return -1; }
	return put(fd, (Iovec *)m->msg_iov, m->msg_iovlen, fl, m->msg_name, m->msg_namelen);
}
ssize_t recvmsg(int fd, struct msghdr *m, int fl) {
	int r[3];
	struct sockaddr_storage s;
	if (m->msg_iovlen < 0 || m->msg_iovlen > IOV_MAX) { errno = EMSGSIZE; return -1; }
	if (get(fd, (Iovec *)m->msg_iov, m->msg_iovlen, fl, &s, r) < 0) return -1;
	if (m->msg_name) give(&s, r[2], m->msg_name, &m->msg_namelen);
	m->msg_controllen = 0;
	m->msg_flags = r[1];
	return r[0];
}
