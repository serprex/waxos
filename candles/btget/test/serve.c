// serve FILE BROKEN    DHT nodes & peers for candle.sh. Node 7000 only knows node 7004, which knows the peers: 7001 has nothing, 7002 has BROKEN, & 7003 FILE.
// 7005 is a peer on the local network, which has FILE & connects to who asks for it
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static void die(const char *s) {
	perror(s);
	exit(1);
}
static int at(int port, int type) {
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(0x7f000001) };
	int s = socket(AF_INET, type, 0);
	if (s < 0 || bind(s, (struct sockaddr *)&a, sizeof a) || (type == SOCK_STREAM && listen(s, 8))) die("bind");
	return s;
}
static void node(int s, int first) {
	unsigned char q[2048];
	struct sockaddr_in a;
	for (;;) {
		socklen_t len = sizeof a;
		ssize_t n = recvfrom(s, q, sizeof q - 1, 0, (struct sockaddr *)&a, &len);
		if (n < 0) die("recvfrom");
		q[n] = 0;
		// the tag, which goes back as it was
		int t = 0;
		while (t < n - 9 && memcmp(q + t, "1:t4:", 5)) t++;
		if (memcmp(q, "d1:ad2:id20:", 12) || t >= n - 9) die("a query that's wrong");
		char r[256];
		int k = snprintf(r, sizeof r, "d1:rd2:id20:aaaaaaaaaaaaaaaaaaaa%s", first ? "5:nodes26:bbbbbbbbbbbbbbbbbbbb" : "6:valuesl");
		for (int port = first ? 7004 : 7001; port <= (first ? 7004 : 7003); port++) {
			if (!first) k += snprintf(r + k, sizeof r - k, "6:");
			memcpy(r + k, "\177\0\0\1", 4);
			r[k + 4] = port >> 8;
			r[k + 5] = port;
			k += 6;
		}
		k += snprintf(r + k, sizeof r - k, first ? "e1:t4:" : "ee1:t4:");
		memcpy(r + k, q + t + 5, 4);
		k += 4;
		k += snprintf(r + k, sizeof r - k, "1:y1:re");
		sendto(s, r, k, 0, (struct sockaddr *)&a, len);
	}
}
static int all(int c, void *p, size_t n) {
	for (size_t k = 0; k < n;) {
		ssize_t r = read(c, (char *)p + k, n - k);
		if (r <= 0) return 0;
		k += r;
	}
	return 1;
}
static unsigned num(const unsigned char *p) { return (unsigned)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
// what's said once both said hello
static void talk(int c, FILE *f) {
	static unsigned char m[68], out[13 + 16384];
	write(c, f ? "\0\0\0\2\5\300" : "\0\0\0\2\5\0", 6);
	while (all(c, m, 4) && num(m) < 64 && all(c, m + 4, num(m))) {
		if (m[4] == 2) write(c, "\0\0\0\1\1", 5);
		if (m[4] != 6 || !f) continue;
		unsigned n = num(m + 13);
		if (n > 16384) die("it wants too much");
		fseek(f, num(m + 5) * 1048576L + num(m + 9), SEEK_SET);
		if (fread(out + 13, 1, n, f) != n) die("it wants what isn't there");
		memcpy(out, "\0\0\0\0\7", 5);
		out[2] = (n + 9) >> 8;
		out[3] = n + 9;
		memcpy(out + 5, m + 5, 8);
		write(c, out, 13 + n);
	}
}
static void peer(int s, const char *name, int wait) {
	static unsigned char m[68];
	FILE *f = name ? fopen(name, "r") : NULL;
	if (name && !f) die(name);
	for (;;) {
		int c = accept(s, NULL, NULL);
		if (c < 0) die("accept");
		// the good one is last, so that the one with BROKEN is asked first
		if (wait) sleep(2);
		if (all(c, m, 68)) {
			write(c, m, 68);
			talk(c, f);
		}
		close(c);
	}
}
static void local(int s, const char *name) {
	char q[1024], *p;
	unsigned char hi[96] = { 0 }, m[68];
	FILE *f = fopen(name, "r");
	if (!f) die(name);
	for (;;) {
		struct sockaddr_in a;
		socklen_t len = sizeof a;
		ssize_t n = recvfrom(s, q, sizeof q - 1, 0, (struct sockaddr *)&a, &len);
		if (n < 0) die("recvfrom");
		q[n] = 0;
		if (strncmp(q, "BT-SEARCH * HTTP/1.1\r\n", 22) || !(p = strstr(q, "\r\nPort: "))) die("not a BT-SEARCH");
		a.sin_port = htons(atoi(p + 8));
		if (!(p = strstr(q, "\r\nInfohash: "))) die("no infohash");
		// first with what isn't a hello, as those that try it encrypted do. That has to be hung up on
		for (int i = 0; i < 2; i++) {
			int c = socket(AF_INET, SOCK_STREAM, 0);
			if (c < 0 || connect(c, (struct sockaddr *)&a, sizeof a)) die("connect");
			if (i) {
				memcpy(hi, "\23BitTorrent protocol", 20);
				for (int k = 0; k < 20; k++) {
					unsigned x;
					sscanf(p + 12 + 2 * k, "%2x", &x);
					hi[28 + k] = x;
				}
			}
			write(c, hi, i ? 68 : 96);
			if (all(c, m, 68)) {
				if (!i || memcmp(m, hi, 20) || memcmp(m + 28, hi + 28, 20)) die("a hello that's wrong");
				talk(c, f);
			}
			close(c);
		}
	}
}
int main(int argc, char **argv) {
	int s[6];
	if (argc != 3) return 2;
	signal(SIGPIPE, SIG_IGN);
	for (int i = 0; i < 6; i++) s[i] = at(7000 + i, i % 4 && i < 5 ? SOCK_STREAM : SOCK_DGRAM);
	puts("ready");
	fflush(stdout);
	for (int i = 1; i < 6; i++) if (!fork()) {
		if (i == 5) local(s[5], argv[1]);
		if (i == 4) node(s[4], 0);
		peer(s[i], i == 1 ? NULL : argv[i == 2 ? 2 : 1], i == 3);
	}
	node(s[0], 1);
}
