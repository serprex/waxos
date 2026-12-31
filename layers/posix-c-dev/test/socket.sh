# sockets inside waxos: AF_UNIX, TCP & UDP on loopback. t.c passes on Linux too, so the two agree
cat >t.c <<'X'
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s (%s)\n", __LINE__, #e, strerror(errno)); bad = 1; } while (0)
#define FAILS(e, want) T((errno = 0, (e) == -1) && errno == (want))
#define CHILD(p) if (fflush(stdout), !((p) = fork()))
#define DONE do { fflush(stdout); _exit(bad); } while (0)
static int ended(pid_t p) {
	int st;
	return waitpid(p, &st, 0) == p && WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}
static volatile int many;
static void count(int s) { (void)s; many++; }
static int events(int fd, int ev, int ms) {
	struct pollfd p = { fd, ev, 0 };
	int n = poll(&p, 1, ms);
	return n < 0 ? -1 : p.revents;
}
static int opt(int fd, int level, int o) {
	int v = -1;
	socklen_t n = sizeof v;
	return getsockopt(fd, level, o, &v, &n) ? -1 : v;
}
static int set(int fd, int level, int o, int v) { return setsockopt(fd, level, o, &v, sizeof v); }
static struct sockaddr_in in4(unsigned a, int port) {
	struct sockaddr_in s;
	memset(&s, 0, sizeof s);
	s.sin_family = AF_INET;
	s.sin_addr.s_addr = htonl(a);
	s.sin_port = htons(port);
	return s;
}
#define AT(a) (struct sockaddr *)&(a), sizeof (a)
// writes n bytes that follow from k, or reads them & checks
static int fill(int fd, int n, int k) {
	unsigned char b[1000];
	for (int i = 0; i < n; ) {
		int c = n - i < 1000 ? n - i : 1000;
		for (int j = 0; j < c; j++) b[j] = (i + j) * 7 + k;
		int w = write(fd, b, c);
		if (w <= 0) return 0;
		i += w;
	}
	return 1;
}
static int check(int fd, int n, int k) {
	unsigned char b[1777];
	for (int i = 0; i < n; ) {
		int c = read(fd, b, n - i < 1777 ? n - i : 1777);
		if (c <= 0) return 0;
		for (int j = 0; j < c; j++) if (b[j] != (unsigned char)((i + j) * 7 + k)) return 0;
		i += c;
	}
	return 1;
}

// who SIGURG is for
static void owner(void) {
	int v[2];
	struct f_owner_ex o = { F_OWNER_PID, 9 };
	T(!socketpair(AF_UNIX, SOCK_STREAM, 0, v));
	T(!fcntl(v[0], F_GETOWN) && !fcntl(v[0], F_GETOWN_EX, &o) && !o.pid);
	T(!fcntl(v[0], F_SETOWN, getpid()) && fcntl(v[0], F_GETOWN) == getpid() && !fcntl(v[1], F_GETOWN));
	T(!fcntl(v[0], F_GETOWN_EX, &o) && o.type == F_OWNER_PID && o.pid == getpid());
	o = (struct f_owner_ex){ F_OWNER_PGRP, getpgrp() };
	T(!fcntl(v[0], F_SETOWN_EX, &o));
	o.pid = 0;
	T(!fcntl(v[0], F_GETOWN_EX, &o) && o.type == F_OWNER_PGRP && o.pid == getpgrp());
	FAILS(fcntl(v[0], F_SETOWN, 999999999), ESRCH);
	o.type = 99;
	FAILS(fcntl(v[0], F_SETOWN_EX, &o), EINVAL);
	T(!fcntl(v[0], F_SETOWN, 0) && !fcntl(v[0], F_GETOWN));
	close(v[0]);
	close(v[1]);
}
static void pair(void) {
	int v[2], st;
	char b[64];
	pid_t p;
	struct stat s;
	FAILS(socketpair(AF_UNIX, SOCK_STREAM, 99, v), EPROTONOSUPPORT);
	FAILS(socketpair(AF_INET, SOCK_STREAM, 0, v), EOPNOTSUPP);
	T(!socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, v));
	T(fcntl(v[0], F_GETFD) == FD_CLOEXEC && !(fcntl(v[0], F_GETFL) & O_NONBLOCK) && (fcntl(v[0], F_GETFL) & O_ACCMODE) == O_RDWR);
	T(!fstat(v[0], &s) && S_ISSOCK(s.st_mode) && !isatty(v[0]));
	FAILS(lseek(v[0], 0, SEEK_CUR), ESPIPE);
	T(events(v[0], POLLIN | POLLOUT, 0) == POLLOUT);
	// more than there's room for, both ways at once
	CHILD(p) {
		pid_t q;
		close(v[0]);
		CHILD(q) { T(fill(v[1], 1000000, 3)); DONE; }
		T(check(v[1], 1000000, 5));
		T(!ended(q));
		DONE;
	}
	close(v[1]);
	pid_t w;
	CHILD(w) { T(fill(v[0], 1000000, 5)); DONE; }
	T(check(v[0], 1000000, 3));
	T(!ended(w) && !ended(p));
	T(read(v[0], b, 1) == 0 && events(v[0], POLLIN, 0) == (POLLIN | POLLHUP));
	// nobody reads any more
	FAILS(send(v[0], "x", 1, MSG_NOSIGNAL), EPIPE);
	CHILD(p) { write(v[0], "x", 1); _exit(0); }
	T(waitpid(p, &st, 0) == p && WIFSIGNALED(st) && WTERMSIG(st) == SIGPIPE);
	signal(SIGPIPE, count);
	FAILS(write(v[0], "x", 1), EPIPE);
	T(many == 1);
	FAILS(send(v[0], "x", 1, 0), EPIPE);
	T(many == 2);
	signal(SIGPIPE, SIG_IGN);
	FAILS(write(v[0], "x", 1), EPIPE);
	T(many == 2 && !close(v[0]));

	T(!socketpair(AF_UNIX, SOCK_STREAM, 0, v));
	struct iovec io[3] = { { "ab", 2 }, { "", 0 }, { "cde", 3 } };
	struct msghdr m = { .msg_iov = io, .msg_iovlen = 3 };
	T(sendmsg(v[0], &m, 0) == 5 && sendmsg(v[0], &m, 0) == 5);
	T(recv(v[1], b, 3, MSG_PEEK) == 3 && !memcmp(b, "abc", 3));
	char c[4], d[60];
	struct iovec to[2] = { { c, 4 }, { d, 60 } };
	m = (struct msghdr){ .msg_iov = to, .msg_iovlen = 2 };
	T(recvmsg(v[1], &m, 0) == 10 && !memcmp(c, "abcd", 4) && !memcmp(d, "eabcde", 6) && !m.msg_flags && !m.msg_controllen);
	FAILS(recv(v[1], b, 9, MSG_DONTWAIT), EAGAIN);
	T(recv(v[1], b, 9, MSG_OOB) == -1);
	CHILD(p) {
		for (int i = 0; i < 9; i++) { write(v[0], "123456789" + i, 1); nanosleep(&(struct timespec){ 0, 2000000 }, NULL); }
		_exit(0);
	}
	T(recv(v[1], b, 9, MSG_WAITALL) == 9 && !memcmp(b, "123456789", 9) && !ended(p));
	// one way at a time
	T(write(v[0], "end", 3) == 3 && !shutdown(v[0], SHUT_WR));
	T(read(v[1], b, 9) == 3 && read(v[1], b, 9) == 0 && events(v[1], POLLIN, 0) == POLLIN);
	T(write(v[1], "back", 4) == 4 && read(v[0], b, 9) == 4);
	FAILS(write(v[0], "x", 1), EPIPE);
	FAILS(shutdown(v[0], 3), EINVAL);
	int f = open("t.c", O_RDONLY);
	FAILS(shutdown(f, 1), ENOTSOCK);
	close(f);
	FAILS(shutdown(77, 1), EBADF);
	close(v[0]);
	close(v[1]);

	// a full one with O_NONBLOCK
	T(!socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK, 0, v) && fcntl(v[1], F_GETFL) & O_NONBLOCK);
	while (write(v[0], b, sizeof b) > 0) ;
	T(errno == EAGAIN && events(v[0], POLLOUT, 0) == 0);
	while (read(v[1], b, sizeof b) > 0) ;
	T(errno == EAGAIN && events(v[0], POLLOUT, 0) == POLLOUT);
	// waits for a time at most, or till a signal
	T(!fcntl(v[0], F_SETFL, 0));
	struct timeval t = { 0, 20000 }, t2;
	socklen_t n = sizeof t2;
	T(!setsockopt(v[0], SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t) && !getsockopt(v[0], SOL_SOCKET, SO_RCVTIMEO, &t2, &n) && !t2.tv_sec && t2.tv_usec >= 20000 && n == sizeof t2);
	FAILS(read(v[0], b, 1), EAGAIN);
	t.tv_usec = 0;
	T(!setsockopt(v[0], SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t));
	struct sigaction a = { .sa_handler = count };
	sigaction(SIGALRM, &a, NULL);
	alarm(1);
	FAILS(read(v[0], b, 1), EINTR);
	close(v[0]);
	close(v[1]);
}

static void named(void) {
	struct sockaddr_un a = { AF_UNIX, "sock" }, b;
	struct stat s;
	socklen_t n = sizeof b;
	char x[9];
	int l = socket(AF_UNIX, SOCK_STREAM, 0), c = socket(AF_UNIX, SOCK_STREAM, 0), k;
	T(l >= 0 && c >= 0);
	FAILS(connect(c, AT(a)), ENOENT);
	FAILS(accept(l, NULL, NULL), EINVAL);
	T(!bind(l, AT(a)) && !stat("sock", &s) && S_ISSOCK(s.st_mode));
	FAILS(bind(c, AT(a)), EADDRINUSE);
	FAILS(connect(c, AT(a)), ECONNREFUSED);
	T(!listen(l, 5) && !connect(c, AT(a)));
	T(!getsockname(l, (struct sockaddr *)&b, &n) && n == 7 && b.sun_family == AF_UNIX && !strcmp(b.sun_path, "sock"));
	n = sizeof b;
	T(!getpeername(c, (struct sockaddr *)&b, &n) && !strcmp(b.sun_path, "sock"));
	n = sizeof b;
	T((k = accept(l, (struct sockaddr *)&b, &n)) >= 0 && n == 2 && b.sun_family == AF_UNIX);
	T(write(c, "hi", 2) == 2 && read(k, x, 9) == 2);
	FAILS(connect(c, AT(a)), EISCONN);
	close(c);
	T(read(k, x, 9) == 0);
	close(k);
	close(l);
	// its file stays
	c = socket(AF_UNIX, SOCK_STREAM, 0);
	FAILS(connect(c, AT(a)), ECONNREFUSED);
	// ENXIO on Linux
	T(open("sock", O_RDONLY) == -1 && (errno == EOPNOTSUPP || errno == ENXIO));
	T(!close(c));
}

static void tcp(void) {
	struct sockaddr_in a = in4(0x7f000001, 0), b;
	socklen_t n = sizeof a;
	char x[64];
	pid_t p[20];
	FAILS(socket(99, SOCK_STREAM, 0), EAFNOSUPPORT);
	FAILS(socket(AF_INET, SOCK_STREAM, IPPROTO_UDP), EPROTONOSUPPORT);
	int l = socket(AF_INET, SOCK_STREAM, 0), c, k;
	T(!set(l, SOL_SOCKET, SO_REUSEADDR, 1) && opt(l, SOL_SOCKET, SO_REUSEADDR) == 1 && !set(l, IPPROTO_TCP, TCP_NODELAY, 1) && opt(l, IPPROTO_TCP, TCP_NODELAY) == 1);
	T(!set(l, SOL_SOCKET, SO_SNDBUF, 9999) && opt(l, SOL_SOCKET, SO_SNDBUF) > 0 && !set(l, SOL_SOCKET, SO_RCVBUF, 9999) && opt(l, SOL_SOCKET, SO_RCVBUF) > 0);
	// Linux only lets root
	T(!opt(l, SOL_SOCKET, SO_DEBUG) && (set(l, SOL_SOCKET, SO_DEBUG, 1) ? errno == EACCES : opt(l, SOL_SOCKET, SO_DEBUG) == 1));
	T(opt(l, SOL_SOCKET, SO_TYPE) == SOCK_STREAM && opt(l, SOL_SOCKET, SO_DOMAIN) == AF_INET && opt(l, SOL_SOCKET, SO_PROTOCOL) == IPPROTO_TCP && !opt(l, SOL_SOCKET, SO_ACCEPTCONN));
	FAILS(set(l, SOL_SOCKET, 999, 1), ENOPROTOOPT);
	FAILS(getpeername(l, (struct sockaddr *)&b, &n), ENOTCONN);
	b = in4(0x08080808, 0);
	FAILS(bind(l, AT(b)), EADDRNOTAVAIL);
	T(!bind(l, AT(a)) && !listen(l, 128) && opt(l, SOL_SOCKET, SO_ACCEPTCONN) == 1);
	n = sizeof a;
	T(!getsockname(l, (struct sockaddr *)&a, &n) && n == sizeof a && a.sin_port && a.sin_addr.s_addr == htonl(0x7f000001) && !strcmp(inet_ntoa(a.sin_addr), "127.0.0.1"));
	T(!events(l, POLLIN | POLLOUT, 0));
	c = socket(AF_INET, SOCK_STREAM, 0);
	FAILS(bind(c, AT(a)), EADDRINUSE);
	T(!connect(c, AT(a)) && events(l, POLLIN, 1000) == POLLIN);
	n = sizeof b;
	T((k = accept4(l, (struct sockaddr *)&b, &n, SOCK_NONBLOCK | SOCK_CLOEXEC)) >= 0 && fcntl(k, F_GETFL) & O_NONBLOCK && fcntl(k, F_GETFD) == FD_CLOEXEC);
	struct sockaddr_in me;
	n = sizeof me;
	T(!getsockname(c, (struct sockaddr *)&me, &n) && me.sin_port == b.sin_port && me.sin_addr.s_addr == b.sin_addr.s_addr);
	FAILS(read(k, x, 1), EAGAIN);
	close(c);
	T(events(k, POLLIN, 1000) & POLLIN && read(k, x, 1) == 0);
	close(k);

	// connecting takes a while, & how it went is told later
	c = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
	FAILS(connect(c, AT(a)), EINPROGRESS);
	T(events(c, POLLOUT, 1000) == POLLOUT && opt(c, SOL_SOCKET, SO_ERROR) == 0);
	T((k = accept(l, NULL, NULL)) >= 0 && write(k, "yes", 3) == 3 && events(c, POLLIN, 1000) == POLLIN && read(c, x, 9) == 3);
	close(k);
	close(c);
	int none = socket(AF_INET, SOCK_STREAM, 0);
	b = in4(0x7f000001, 0);
	n = sizeof b;
	T(!bind(none, AT(b)) && !getsockname(none, (struct sockaddr *)&b, &n));
	c = socket(AF_INET, SOCK_STREAM, 0);
	FAILS(connect(c, AT(b)), ECONNREFUSED);
	close(c);
	c = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
	FAILS(connect(c, AT(b)), EINPROGRESS);
	fd_set r, w;
	FD_ZERO(&r);
	FD_ZERO(&w);
	FD_SET(c, &r);
	FD_SET(c, &w);
	T(select(c + 1, &r, &w, NULL, &(struct timeval){ 1, 0 }) == 2 && FD_ISSET(c, &r) && FD_ISSET(c, &w));
	T(events(c, POLLOUT, 0) & POLLERR && opt(c, SOL_SOCKET, SO_ERROR) == ECONNREFUSED && opt(c, SOL_SOCKET, SO_ERROR) == 0);
	close(c);
	close(none);

	// 20 at a time, each in a process of its own on both sides
	for (int i = 0; i < 20; i++) CHILD(p[i]) {
		c = socket(AF_INET, SOCK_STREAM, 0);
		T(!connect(c, AT(a)) && fill(c, 100000, i) && !shutdown(c, SHUT_WR) && check(c, 100000, i + 1) && read(c, x, 1) == 0);
		DONE;
	}
	for (int i = 0; i < 20; i++) {
		pid_t q;
		T((k = accept(l, NULL, NULL)) >= 0);
		CHILD(q) {
			unsigned char b1[100000];
			T(recv(k, b1, sizeof b1, MSG_WAITALL) == sizeof b1);
			for (int j = 0; j < 100000; j++) b1[j]++;
			T(read(k, x, 1) == 0);
			for (int j = 0, d; j < 100000; j += d) if ((d = write(k, b1 + j, 100000 - j)) <= 0) { T(0); break; }
			DONE;
		}
		close(k);
	}
	for (int i = 0, st; i < 40; i++) T(wait(&st) > 0 && !st);
	close(l);
	c = socket(AF_INET, SOCK_STREAM, 0);
	FAILS(connect(c, AT(a)), ECONNREFUSED);
	close(c);
	// the port is free again at once
	l = socket(AF_INET, SOCK_STREAM, 0);
	set(l, SOL_SOCKET, SO_REUSEADDR, 1);
	T(!bind(l, AT(a)) && !listen(l, 1) && !close(l));
}

static void six(void) {
	struct sockaddr_in6 a = { .sin6_family = AF_INET6, .sin6_addr = IN6ADDR_ANY_INIT }, b;
	socklen_t n = sizeof a;
	int l = socket(AF_INET6, SOCK_STREAM, 0), c = socket(AF_INET, SOCK_STREAM, 0), k;
	T(!set(l, IPPROTO_IPV6, IPV6_V6ONLY, 0) && !bind(l, AT(a)) && !listen(l, 5) && !getsockname(l, (struct sockaddr *)&a, &n) && n == sizeof a);
	struct sockaddr_in d = in4(0x7f000001, ntohs(a.sin6_port));
	T(!connect(c, AT(d)));
	n = sizeof b;
	T((k = accept(l, (struct sockaddr *)&b, &n)) >= 0 && n == sizeof b && IN6_IS_ADDR_V4MAPPED(&b.sin6_addr) && b.sin6_addr.s6_addr[12] == 127);
	close(k);
	close(c);
	a.sin6_addr = in6addr_loopback;
	c = socket(AF_INET6, SOCK_STREAM, 0);
	struct sockaddr_storage other = { AF_INET };
	FAILS(connect(c, AT(other)), EAFNOSUPPORT);
	T(!connect(c, AT(a)));
	n = sizeof b;
	T((k = accept(l, (struct sockaddr *)&b, &n)) >= 0 && IN6_IS_ADDR_LOOPBACK(&b.sin6_addr) && !IN6_IS_ADDR_UNSPECIFIED(&b.sin6_addr));
	close(k);
	close(c);
	close(l);
}

static void dgram(void) {
	int v[2], k, n = 0;
	char b[70000];
	pid_t p;
	struct sockaddr_un a = { AF_UNIX, "dsock" }, a2 = { AF_UNIX, "dsock2" }, from;
	socklen_t l = sizeof from;
	T(!socketpair(AF_UNIX, SOCK_DGRAM, 0, v) && opt(v[0], SOL_SOCKET, SO_TYPE) == SOCK_DGRAM);
	// each stays whole, empty ones too
	struct iovec io[3] = { { "ab", 2 }, { "", 0 }, { "cde", 3 } };
	T(sendmsg(v[0], &(struct msghdr){ .msg_iov = io, .msg_iovlen = 3 }, 0) == 5 && send(v[0], "", 0, 0) == 0 && write(v[0], "fgh", 3) == 3);
	T(events(v[1], POLLIN, 0) == POLLIN && recv(v[1], b, 9, MSG_PEEK) == 5 && read(v[1], b, 9) == 5 && !memcmp(b, "abcde", 5) && read(v[1], b, 9) == 0);
	char c[1], d[1];
	struct iovec to[2] = { { c, 1 }, { d, 1 } };
	struct msghdr m = { .msg_iov = to, .msg_iovlen = 2 };
	T(recvmsg(v[1], &m, 0) == 2 && m.msg_flags == MSG_TRUNC && *c == 'f' && *d == 'g');
	FAILS(recv(v[1], b, 9, MSG_DONTWAIT), EAGAIN);
	FAILS(listen(v[0], 5), EOPNOTSUPP);
	FAILS(accept(v[0], NULL, NULL), EOPNOTSUPP);
	// a full queue has the sender wait, so all come, in their order
	CHILD(p) {
		for (int i = 0; i < 2000; i++) { memcpy(b, &i, 4); T(send(v[0], b, 500, 0) == 500); }
		DONE;
	}
	for (int i = 0; i < 2000; i++) { T(recv(v[1], b, sizeof b, 0) == 500); memcpy(&k, b, 4); n += k == i; }
	T(n == 2000 && !ended(p));
	// no signal, as that's for streams
	many = 0;
	signal(SIGPIPE, count);
	T(!shutdown(v[0], SHUT_WR));
	FAILS(write(v[0], "x", 1), EPIPE);
	FAILS(send(v[0], "x", 1, 0), EPIPE);
	T(!many);
	T(send(v[1], "last", 4, 0) == 4 && !close(v[1]) && recv(v[0], b, 9, 0) == 4);
	close(v[0]);

	int s = socket(AF_UNIX, SOCK_DGRAM, 0), t = socket(AF_UNIX, SOCK_DGRAM, 0), st = socket(AF_UNIX, SOCK_STREAM, 0);
	T(!bind(s, AT(a)) && !bind(t, AT(a2)));
	FAILS(connect(st, AT(a)), EPROTOTYPE);
	close(st);
	T(sendto(t, "hi", 2, 0, AT(a)) == 2 && recvfrom(s, b, 9, 0, (struct sockaddr *)&from, &l) == 2 && !strcmp(from.sun_path, "dsock2"));
	// the address that came is where to answer
	T(sendto(s, "yes", 3, 0, (struct sockaddr *)&from, l) == 3 && recv(t, b, 9, 0) == 3);
	T(!connect(t, AT(a)) && send(t, "x", 1, 0) == 1 && recv(s, b, 9, 0) == 1 && !close(s));
	FAILS(send(t, "x", 1, 0), ECONNREFUSED);
	T(send(t, "x", 1, 0) == -1 && (errno == EDESTADDRREQ || errno == ENOTCONN));
	close(t);
}

static void udp(void) {
	struct sockaddr_in a = in4(0x7f000001, 0), b, c;
	socklen_t n = sizeof a;
	char x[70000];
	pid_t p;
	int s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP), t = socket(AF_INET, SOCK_DGRAM, 0), u;
	FAILS(socket(AF_INET, SOCK_DGRAM, IPPROTO_TCP), EPROTONOSUPPORT);
	T(opt(s, SOL_SOCKET, SO_PROTOCOL) == IPPROTO_UDP && !set(s, SOL_SOCKET, SO_BROADCAST, 1) && opt(s, SOL_SOCKET, SO_BROADCAST) == 1);
	T(!bind(s, AT(a)) && !getsockname(s, (struct sockaddr *)&a, &n) && a.sin_port);
	FAILS(bind(t, AT(a)), EADDRINUSE);
	// TCP has ports of its own
	u = socket(AF_INET, SOCK_STREAM, 0);
	T(!bind(u, AT(a)) && !close(u));
	FAILS(send(t, "x", 1, 0), EDESTADDRREQ);
	FAILS(sendto(t, x, 65508, 0, AT(a)), EMSGSIZE);
	// a server that answers whoever asks
	CHILD(p) {
		for (int i = 0; i < 3; i++) {
			n = sizeof c;
			int k = recvfrom(s, x, sizeof x, 0, (struct sockaddr *)&c, &n);
			x[0]++;
			T(k > 0 && n == sizeof c && sendto(s, x, k, 0, (struct sockaddr *)&c, n) == k);
		}
		DONE;
	}
	memset(x, 'a', sizeof x);
	T(sendto(t, x, 65507, 0, AT(a)) == 65507 && events(t, POLLIN, 3000) == POLLIN);
	n = sizeof c;
	T(recvfrom(t, x, sizeof x, 0, (struct sockaddr *)&c, &n) == 65507 && *x == 'b' && x[65506] == 'a' && c.sin_port == a.sin_port && c.sin_addr.s_addr == a.sin_addr.s_addr);
	n = sizeof b;
	T(!getsockname(t, (struct sockaddr *)&b, &n) && b.sin_port && b.sin_addr.s_addr == INADDR_ANY);
	FAILS(getpeername(t, (struct sockaddr *)&b, &n), ENOTCONN);
	// connected
	T(!connect(t, AT(a)) && send(t, "c", 1, 0) == 1 && recv(t, x, 9, 0) == 1 && *x == 'd');
	n = sizeof b;
	T(!getpeername(t, (struct sockaddr *)&b, &n) && b.sin_port == a.sin_port && !getsockname(t, (struct sockaddr *)&b, &n) && b.sin_addr.s_addr == a.sin_addr.s_addr);
	T(write(t, "e", 1) == 1 && read(t, x, 9) == 1 && *x == 'f' && !ended(p));
	// only who it's connected to can reach it
	u = socket(AF_INET, SOCK_DGRAM, 0);
	T(sendto(u, "no", 2, 0, AT(b)) == 2 && events(t, POLLIN, 20) == 0);
	close(u);
	// nobody's there any more, which the next call tells
	close(s);
	T(send(t, "x", 1, 0) == 1 && events(t, POLLIN, 1000) & POLLERR);
	FAILS(recv(t, x, 9, 0), ECONNREFUSED);
	struct sockaddr none = { AF_UNSPEC };
	T(!connect(t, &none, sizeof none));
	FAILS(send(t, "x", 1, 0), EDESTADDRREQ);
	struct timeval w = { 0, 20000 };
	T(!setsockopt(t, SOL_SOCKET, SO_RCVTIMEO, &w, sizeof w));
	FAILS(recv(t, x, 9, 0), EAGAIN);
	// IPv6 hears IPv4 too, & answers
	struct sockaddr_in6 a6 = { .sin6_family = AF_INET6 }, f6;
	s = socket(AF_INET6, SOCK_DGRAM, 0);
	n = sizeof a6;
	T(!set(s, IPPROTO_IPV6, IPV6_V6ONLY, 0) && !bind(s, AT(a6)) && !getsockname(s, (struct sockaddr *)&a6, &n));
	a.sin_port = a6.sin6_port;
	n = sizeof f6;
	T(sendto(t, "4", 1, 0, AT(a)) == 1 && recvfrom(s, x, 9, 0, (struct sockaddr *)&f6, &n) == 1 && IN6_IS_ADDR_V4MAPPED(&f6.sin6_addr));
	T(sendto(s, "ok", 2, 0, AT(f6)) == 2 && recv(t, x, 9, 0) == 2);
	close(s);
	close(t);
}

int main(void) {
	T(inet_addr("127.1") == htonl(0x7f000001) && inet_addr("0x7f.0.0.010") == htonl(0x7f000008) && inet_addr("256.1.1.1") == (in_addr_t)-1 && inet_addr("1.2.3") == htonl(0x01020003) && inet_addr("x") == (in_addr_t)-1 && inet_addr("1.2.3.4.5") == (in_addr_t)-1);
	T(sizeof(struct sockaddr_storage) == 128 && sizeof(struct sockaddr_in) == 16 && sizeof(struct sockaddr_in6) == 28 && sizeof(struct sockaddr) == 16);
	owner();
	pair();
	named();
	tcp();
	six();
	dgram();
	udp();
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
# the tools know its file
ok 0 '' test -S sock
ok 0 'srwxr-xr-x\n' sh -c 'ls -l sock | cut -c1-10'
ok 0 'sock\n' find sock -type s
