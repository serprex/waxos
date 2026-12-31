// Both sides of net.sh, which runs them in waxos, & on Linux itself: they must see the same
//   net addr                this computer's address, or nothing if it has no network
//   net serve FILE [PORT]   puts its TCP & UDP ports in FILE. Both are PORT if that's given. A UDP message "quit" ends it
//   net talk ADDR TCP UDP [ME [forwarded]]   says what goes wrong. The server is somewhere else, but on this computer, unless ME is there:
//                           this one's address. forwarded is for one behind QEMU's hostfwd, which makes a plain end of a reset
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
static int bad;
#define T(e) do if (errno = 0, !(e)) { printf("line %d: %s (%s)\n", __LINE__, #e, strerror(errno)); bad = 1; } while (0)
#define FAILS(e, want) T((e) == -1 && errno == (want))
#define AT(a) (struct sockaddr *)&(a), sizeof (a)
enum { MANY = 1000000, ALL = 20 };
static struct sockaddr_in in4(const char *a, int port) {
	struct sockaddr_in s = { .sin_family = AF_INET, .sin_port = htons(port) };
	inet_pton(AF_INET, a, &s.sin_addr);
	return s;
}
static struct sockaddr_in name(int fd, int its) {
	struct sockaddr_in s = { 0 };
	socklen_t n = sizeof s;
	T(!(its ? getpeername : getsockname)(fd, (struct sockaddr *)&s, &n) && n == sizeof s);
	return s;
}
static int events(int fd, int ev, int ms) {
	struct pollfd p = { fd, ev };
	return poll(&p, 1, ms) < 0 ? -1 : p.revents;
}
static int error(int fd) {
	int v = -1;
	socklen_t n = sizeof v;
	return getsockopt(fd, SOL_SOCKET, SO_ERROR, &v, &n) ? -1 : v;
}
static int all(int fd, const char *b, int n) {
	for (int k; n > 0; b += k, n -= k) if ((k = write(fd, b, n)) <= 0) return 0;
	return 1;
}

// By the first byte: e adds 1 to each after it & sends them back, s only counts them, & r is cut off at once
static int serve(const char *file, int port) {
	struct sockaddr_in any = in4("0.0.0.0", port);
	int l = socket(AF_INET, SOCK_STREAM, 0), u = socket(AF_INET, SOCK_DGRAM, 0), n = 2, last = -1;
	struct { int kind, sum; } c[64];
	struct pollfd p[64] = { { l, POLLIN }, { u, POLLIN } };
	static char b[70000];
	T(!bind(l, AT(any)) && !listen(l, ALL) && !bind(u, AT(any)));
	FILE *f = fopen("ports", "w");
	fprintf(f, "%d %d\n", ntohs(name(l, 0).sin_port), ntohs(name(u, 0).sin_port));
	fclose(f);
	rename("ports", file);
	if (port) puts("serving"), fflush(stdout);
	signal(SIGPIPE, SIG_IGN);
	for (;;) {
		if (poll(p, n, 30000) <= 0) return puts("the server waited too long"), 1;
		if (p[1].revents) {
			struct sockaddr_in who;
			socklen_t len = sizeof who;
			int k = recvfrom(u, b, sizeof b, 0, (struct sockaddr *)&who, &len);
			if (k == 4 && !memcmp(b, "quit", 4)) return bad;
			if (k == 4 && !memcmp(b, "last", 4)) k = snprintf(b, sizeof b, "%d", last);
			else if (k > 0) b[0]++;
			T(k >= 0 && sendto(u, b, k, 0, (struct sockaddr *)&who, len) == k);
		}
		for (int i = 2; i < n; i++) if (p[i].revents) {
			int k = read(p[i].fd, b, sizeof b), at = !c[i].kind && k > 0;
			if (at) c[i].kind = *b;
			if (k > 0) c[i].sum += k;
			if (k > 0 && c[i].kind == 'e') {
				for (int j = at; j < k; j++) b[j]++;
				all(p[i].fd, b + at, k - at);
			}
			if (c[i].kind == 'r') setsockopt(p[i].fd, SOL_SOCKET, SO_LINGER, &(struct linger){ 1, 0 }, sizeof(struct linger));
			if (k <= 0 || c[i].kind == 'r') {
				if (c[i].kind == 's') last = c[i].sum;
				close(p[i].fd);
				n--;
				p[i] = p[n];
				c[i] = c[n];
				i--;
			}
		}
		if (p[0].revents && n < 64) {
			p[n] = (struct pollfd){ accept(l, NULL, NULL), POLLIN };
			memset(c + n, 0, sizeof *c);
			if (p[n].fd >= 0) n++;
		}
	}
}

static struct sockaddr_in tcp, udp;
static const char *ip, *mine;
static int far, forwarded;
static int dial(char kind) {
	int s = socket(AF_INET, SOCK_STREAM, 0);
	T(!connect(s, AT(tcp)) && write(s, &kind, 1) == 1);
	return s;
}
static void streams(void) {
	static char b[MANY], x[MANY];
	int s = dial('e'), st;
	pid_t p;
	struct sockaddr_in me = name(s, 0), it = name(s, 1);
	T(it.sin_port == tcp.sin_port && it.sin_addr.s_addr == tcp.sin_addr.s_addr && me.sin_port && me.sin_addr.s_addr == in4(mine, 0).sin_addr.s_addr);
	// all of it both ways at once
	for (int i = 0; i < MANY; i++) b[i] = i * 7 + i / 1000;
	fflush(stdout);
	if (!(p = fork())) _exit(!all(s, b, MANY) || shutdown(s, SHUT_WR));
	T(recv(s, x, MANY, MSG_WAITALL) == MANY);
	for (int i = 0; i < MANY; i++) if (x[i] != (char)(b[i] + 1)) { T(!"the same bytes"); break; }
	T(read(s, x, 1) == 0 && waitpid(p, &st, 0) == p && !st);
	T(events(s, POLLIN, 0) == (POLLIN | POLLHUP));
	signal(SIGPIPE, SIG_IGN);
	FAILS(write(s, x, 1), EPIPE);
	close(s);

	s = dial('e');
	T(write(s, "abc", 3) == 3 && events(s, POLLIN, 5000) == POLLIN);
	T(recv(s, x, 1, MSG_PEEK) == 1 && *x == 'b' && recv(s, x, 3, MSG_WAITALL) == 3 && !memcmp(x, "bcd", 3));
	FAILS(recv(s, x, 1, MSG_DONTWAIT), EAGAIN);
	struct timeval t = { 0, 20000 };
	T(!setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t));
	FAILS(read(s, x, 1), EAGAIN);
	T(events(s, POLLIN | POLLOUT, 0) == POLLOUT);
	FAILS(connect(s, AT(tcp)), EISCONN);
	T(!shutdown(s, SHUT_RD) && read(s, x, 1) == 0);
	close(s);

	// one that's cut off
	s = dial('r');
	T(events(s, POLLIN, 5000) & POLLIN);
	if (!forwarded) FAILS(read(s, x, 1), ECONNRESET);
	T(read(s, x, 1) == 0);
	close(s);

	// connecting takes a while, & how it went is told later
	s = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
	FAILS(connect(s, AT(tcp)), EINPROGRESS);
	T(events(s, POLLOUT, 5000) == POLLOUT && !error(s));
	// nobody takes back what it sends, so in the end there's no room
	T(write(s, "e", 1) == 1);
	int sum = 0, k;
	while ((k = write(s, b, 50000)) > 0) sum += k;
	int e = errno;
	T(k == -1 && e == EAGAIN && sum > 0);
	while (sum > 0) {
		if (!(events(s, POLLIN, 5000) & POLLIN) || (k = read(s, x, MANY)) <= 0) { T(!"all came back"); break; }
		sum -= k;
	}
	T(sum == 0 && events(s, POLLOUT, 5000) == POLLOUT);
	close(s);

	// many at once
	int v[ALL];
	for (int i = 0; i < ALL; i++) v[i] = dial('e');
	for (int i = 0; i < ALL; i++) { *x = i; T(write(v[i], x, 1) == 1); }
	for (int i = 0; i < ALL; i++) { T(read(v[i], x, 1) == 1 && *x == i + 1); close(v[i]); }

	// what it wrote gets there, though it ends right after
	if (!(p = fork())) { s = dial('s'); _exit(!all(s, b, 300000)); }
	T(waitpid(p, &st, 0) == p && !st);
}
static void ports(void) {
	struct sockaddr_in any = in4("0.0.0.0", 0), a;
	int l = socket(AF_INET, SOCK_STREAM, 0), s = socket(AF_INET, SOCK_STREAM, 0), k, w;
	// the server has it, wherever that is
	any.sin_port = tcp.sin_port;
	if (!far) FAILS(bind(l, AT(any)), EADDRINUSE);
	any.sin_port = 0;
	a = in4("192.0.2.1", 0);
	FAILS(bind(l, AT(a)), EADDRNOTAVAIL);
	// one for all addresses hears those in here, & from outside
	T(!bind(l, AT(any)) && !listen(l, 5));
	int port = ntohs(name(l, 0).sin_port);
	T(port && events(l, POLLIN, 0) == 0);
	a = in4("127.0.0.1", port);
	T(!connect(s, AT(a)) && events(l, POLLIN, 5000) == POLLIN && (k = accept(l, NULL, NULL)) >= 0 && name(k, 1).sin_addr.s_addr == a.sin_addr.s_addr);
	T(write(s, "in", 2) == 2 && read(k, &w, 4) == 2);
	close(s);
	close(k);
	s = socket(AF_INET, SOCK_STREAM, 0);
	a = in4(mine, port);
	T(!connect(s, AT(a)) && events(l, POLLIN, 5000) == POLLIN && (k = accept(l, NULL, NULL)) >= 0 && name(k, 1).sin_port == name(s, 0).sin_port);
	T(write(s, "out", 3) == 3 && read(k, &w, 4) == 3 && write(k, "x", 1) == 1 && read(s, &w, 4) == 1);
	close(k);
	T(read(s, &w, 4) == 0);
	close(s);
	close(l);
	// now nobody listens there
	s = socket(AF_INET, SOCK_STREAM, 0);
	FAILS(connect(s, AT(a)), ECONNREFUSED);
	close(s);
	s = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
	FAILS(connect(s, AT(a)), EINPROGRESS);
	T(events(s, POLLOUT, 5000) & POLLERR && error(s) == ECONNREFUSED && !error(s));
	close(s);
	// from a port of its choice
	l = socket(AF_INET, SOCK_STREAM, 0);
	T(!bind(l, AT(any)));
	port = name(l, 0).sin_port;
	T(!connect(l, AT(tcp)) && name(l, 0).sin_port == port && !close(l));
}
static void messages(void) {
	static char b[70000];
	struct sockaddr_in a, any = in4("0.0.0.0", 0);
	socklen_t n = sizeof a;
	int s = socket(AF_INET, SOCK_DGRAM, 0), k;
	memset(b, 'a', sizeof b);
	T(sendto(s, b, 60000, 0, AT(udp)) == 60000 && events(s, POLLIN, 5000) == POLLIN);
	T(recvfrom(s, b, sizeof b, 0, (struct sockaddr *)&a, &n) == 60000 && *b == 'b' && b[59999] == 'a' && a.sin_port == udp.sin_port && a.sin_addr.s_addr == udp.sin_addr.s_addr);
	T(name(s, 0).sin_port && name(s, 0).sin_addr.s_addr == INADDR_ANY);
	// an empty one, & one there's no room for
	T(sendto(s, b, 0, 0, AT(udp)) == 0 && events(s, POLLIN, 5000) == POLLIN && recv(s, b, 9, 0) == 0);
	T(sendto(s, "long", 4, 0, AT(udp)) == 4 && recv(s, b, 2, MSG_PEEK) == 2 && recv(s, b, 2, 0) == 2 && !memcmp(b, "mo", 2));
	FAILS(recv(s, b, 9, MSG_DONTWAIT), EAGAIN);
	// the same socket for both. This end has another address then
	int in = socket(AF_INET, SOCK_DGRAM, 0);
	a = in4("127.0.0.1", 0);
	T(!bind(in, AT(a)));
	a = name(in, 0);
	T(sendto(s, "in", 2, 0, AT(a)) == 2 && recvfrom(in, b, 9, 0, (struct sockaddr *)&a, &n) == 2 && a.sin_port == name(s, 0).sin_port);
	close(in);
	// connected
	T(!connect(s, AT(udp)) && name(s, 0).sin_addr.s_addr == in4(mine, 0).sin_addr.s_addr && name(s, 1).sin_port == udp.sin_port);
	T(write(s, "c", 1) == 1 && read(s, b, 9) == 1 && *b == 'd');
	struct sockaddr none = { AF_UNSPEC };
	T(!connect(s, &none, sizeof none));
	FAILS(send(s, "x", 1, 0), EDESTADDRREQ);
	close(s);
	// nobody's there
	k = socket(AF_INET, SOCK_DGRAM, 0);
	T(!bind(k, AT(any)));
	a = in4(mine, ntohs(name(k, 0).sin_port));
	close(k);
	s = socket(AF_INET, SOCK_DGRAM, 0);
	T(!connect(s, AT(a)) && send(s, "x", 1, 0) == 1 && events(s, POLLIN, 5000) & POLLERR);
	FAILS(recv(s, b, 9, 0), ECONNREFUSED);
	T(!connect(s, AT(udp)));
	// till all of the last stream is there
	for (int i = 0; i < 100; i++) {
		T(send(s, "last", 4, 0) == 4 && (k = recv(s, b, 99, 0)) > 0);
		b[k > 0 ? k : 0] = 0;
		if (atoi(b) == 300001) break;
		poll(NULL, 0, 20);
	}
	T(atoi(b) == 300001);
	close(s);
}

int main(int c, char **v) {
	if (c == 2 && !strcmp(v[1], "addr")) {
		// nothing is sent. The address is for documentation
		struct sockaddr_in a = in4("192.0.2.1", 9);
		int s = socket(AF_INET, SOCK_DGRAM, 0);
		return connect(s, AT(a)) || puts(inet_ntoa(name(s, 0).sin_addr)) < 0;
	}
	if (c > 2 && !strcmp(v[1], "serve")) return serve(v[2], c > 3 ? atoi(v[3]) : 0);
	if (c < 5) return 2;
	far = c > 5;
	forwarded = c > 6;
	tcp = in4(ip = v[2], atoi(v[3]));
	mine = far ? v[5] : ip;
	udp = in4(ip, atoi(v[4]));
	alarm(40);
	streams();
	ports();
	messages();
	int s = socket(AF_INET, SOCK_DGRAM, 0);
	T(sendto(s, "quit", 4, 0, AT(udp)) == 4);
	puts(bad ? "bad" : "all right");
	return bad;
}
