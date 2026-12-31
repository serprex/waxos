// btget [-d HOST:PORT] [-l HOST:PORT] MAGNET SIZE ROOT    writes a file of SIZE bytes to stdout, once all of it is here & has that Merkle root. Else it writes nothing.
// MAGNET is that of a BitTorrent v2 torrent with one file, in pieces of 1 MiB: magnet:?xt=urn:btmh:1220INFOHASH. ROOT is what v2 calls its pieces root.
// Peers are found by DHT, & from each x.pe=HOST:PORT in MAGNET. -d has it ask that DHT node first, & not the usual ones.
// It also tells the local network what it wants, on 239.192.152.143:6771 or where -l says. Peers there that have it then connect to port 6881 here,
// or another if that's taken.
// It only downloads, & all from one peer, so it's known who gave a bad file. It then tries another. IPv4 only.
// Status: 0, 1 when it can't get it, 2 when used wrong
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

typedef unsigned char byte;
enum {
	BLOCK = 16384, PIECE = 1048576, MOST = 1 << 30,
	NODES = 256, PEERS = 64, CONNS = 8, AHEAD = 32, CALLERS = 4, // of nodes & peers known, connections we make at once, blocks asked for at once, & peers that connect to us
	STEP = 250, QUIET = 30000, AGAIN = 20000, GIVEUP = 90000, TELL = 60000, // in ms
	PORT = 6881,
};
static void die(const char *s) {
	fprintf(stderr, "btget: %s\n", s);
	exit(1);
}
static long long now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

void sha256(byte *out, const byte *p, size_t n); // in sha256.wa

// ---- the file

static byte *file, *have; // have is 1 for each block that's here
static size_t size, blocks, here;
static byte want[32], hash[32]; // its Merkle root, & the torrent's infohash

// hashes of blocks, then of each 2 of those, until there's one. Where one is missing at the end it's 0, or what 0s give further up
static int is_good(void) {
	byte *h = malloc((blocks + 1) * 32), pad[64] = { 0 };
	size_t n = blocks;
	if (!h) die("no memory");
	for (size_t i = 0; i < n; i++) sha256(h + 32 * i, file + i * BLOCK, i < n - 1 ? BLOCK : size - i * BLOCK);
	while (n > 1) {
		if (n % 2) memcpy(h + 32 * n++, pad, 32);
		n /= 2;
		for (size_t i = 0; i < n; i++) sha256(h + 32 * i, h + 64 * i, 64);
		sha256(pad, pad, 64);
		memcpy(pad + 32, pad, 32);
	}
	int same = !memcmp(h, want, 32);
	free(h);
	return same;
}

// ---- peers

struct addr { byte ip[4], port[2]; };
struct peer { struct addr at; enum { NEW, TRIED, BAD } state; int came; }; // came is 1 if it connected to us, so its port is no good to call
static struct peer peers[PEERS];
static int npeers;
struct conn {
	int fd; // -1 when it's not in use
	struct peer *peer;
	int up, shaken, open; // whether it's connected & knows what we want, has said hello, & lets us ask
	long long last; // when it last did something
	size_t n; // of bytes in buf
	byte *has; // pieces it has, & how many
	size_t nhas;
	byte buf[BLOCK + 64];
};
static struct conn conns[CONNS + CALLERS]; // those that connect to us are last, so there's always room for some
static struct conn *from; // who we get the file from
static size_t next, waiting; // the block to ask for next, & how many were asked for but aren't here

static void add_peer(const byte *p) {
	if (!p[4] && !p[5]) return;
	for (int i = 0; i < npeers; i++) if (!memcmp(&peers[i].at, p, 6)) return;
	// the rest is for those that connect to us
	if (npeers >= PEERS - CALLERS) return;
	memcpy(&peers[npeers++].at, p, 6);
}
static void sockaddr_of(struct sockaddr_in *a, const struct addr *p) {
	memset(a, 0, sizeof *a);
	a->sin_family = AF_INET;
	memcpy(&a->sin_addr, p->ip, 4);
	memcpy(&a->sin_port, p->port, 2);
}
static void hang_up(struct conn *c) {
	close(c->fd);
	c->fd = -1;
	free(c->has);
	if (from == c) from = NULL;
}
static void start(struct conn *c, struct peer *p, int fd) {
	memset(c, 0, sizeof *c);
	c->fd = fd;
	c->peer = p;
	c->last = now();
	if (!(c->has = calloc(size / PIECE + 1, 1))) die("no memory");
}
static void call(struct conn *c, struct peer *p) {
	struct sockaddr_in a;
	p->state = TRIED;
	sockaddr_of(&a, &p->at);
	int fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
	if (fd < 0) return;
	if (connect(fd, (struct sockaddr *)&a, sizeof a) && errno != EINPROGRESS) {
		close(fd);
		return;
	}
	start(c, p, fd);
}
// what's sent is always little, so if there's no room for it something is wrong
static int say(struct conn *c, const void *p, size_t n) { return write(c->fd, p, n) == (ssize_t)n; }
static int hello(struct conn *c) {
	byte hi[68] = "\23BitTorrent protocol";
	hi[27] = 0x10; // v2
	memcpy(hi + 28, hash, 20);
	memcpy(hi + 48, "-WX0001-", 8);
	getentropy(hi + 56, 12);
	return say(c, hi, 68);
}
static void put32(byte *p, uint32_t x) { for (int i = 0; i < 4; i++) p[i] = x >> (24 - 8 * i); }
static uint32_t get32(const byte *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
static size_t length_of(size_t block) { return block < blocks - 1 ? BLOCK : size - block * BLOCK; }
static size_t pieces(void) { return (size + PIECE - 1) / PIECE; }

static int ask_more(struct conn *c) {
	byte q[17] = { 0, 0, 0, 13, 6 };
	for (; next < blocks && waiting < AHEAD; next++) {
		if (have[next]) continue;
		put32(q + 5, next / (PIECE / BLOCK));
		put32(q + 9, next % (PIECE / BLOCK) * BLOCK);
		put32(q + 13, length_of(next));
		if (!say(c, q, 17)) return 0;
		waiting++;
	}
	return 1;
}
static void got_piece(struct conn *c, size_t k) {
	if (k < pieces() && !c->has[k]) c->has[k] = 1, c->nhas++;
}
// one message, without its length. Gives 0 if it's no good
static int hear(struct conn *c, const byte *p, size_t n) {
	if (!n) return 1;
	switch (*p) {
	case 0:
		c->open = 0;
		// it won't send what we asked for
		if (from == c) next = waiting = 0;
		return 1;
	case 1:
		c->open = 1;
		return from != c || ask_more(c);
	case 4:
		if (n != 5) return 0;
		got_piece(c, get32(p + 1));
		return 1;
	case 5:
		if (n - 1 != (pieces() + 7) / 8) return 0;
		for (size_t i = 0; i < pieces(); i++) if (p[1 + i / 8] >> (7 - i % 8) & 1) got_piece(c, i);
		return 1;
	case 7: {
		if (n < 9) return 0;
		size_t piece = get32(p + 1), at = get32(p + 5);
		if (piece >= pieces() || at >= PIECE || at % BLOCK) return 0;
		size_t b = piece * (PIECE / BLOCK) + at / BLOCK;
		if (b >= blocks || n - 9 != length_of(b)) return 0;
		if (from != c || have[b]) return 1;
		memcpy(file + b * BLOCK, p + 9, n - 9);
		have[b] = 1;
		here++;
		if (waiting) waiting--;
		return ask_more(c);
	}
	}
	return 1;
}
// reads what came from a peer. Gives 0 if we're done with it
static int listen_to(struct conn *c) {
	ssize_t r = read(c->fd, c->buf + c->n, sizeof c->buf - c->n);
	if (r < 0 && (errno == EAGAIN || errno == EINTR)) return 1;
	if (r <= 0) return 0;
	c->n += r;
	size_t at = 0;
	if (!c->shaken) {
		if (c->n < 68) return 1;
		if (memcmp(c->buf, "\23BitTorrent protocol", 20) || memcmp(c->buf + 28, hash, 20)) return 0;
		// one that connects to us may try it encrypted first, which ends above. It then connects again without
		if (c->peer->came && !hello(c)) return 0;
		if (!say(c, "\0\0\0\1\2", 5)) return 0;
		c->shaken = 1;
		c->last = now();
		at = 68;
	}
	while (c->n - at >= 4) {
		size_t n = get32(c->buf + at);
		if (n > sizeof c->buf - 4) return 0;
		if (c->n - at - 4 < n) break;
		// what says nothing doesn't count, or a peer could keep us forever
		size_t had = here;
		if (!hear(c, c->buf + at + 4, n)) return 0;
		if (here > had) c->last = now();
		at += 4 + n;
	}
	memmove(c->buf, c->buf + at, c->n -= at);
	return 1;
}
static int greet(struct conn *c) {
	int e = 0;
	socklen_t n = sizeof e;
	if (getsockopt(c->fd, SOL_SOCKET, SO_ERROR, &e, &n) || e) return 0;
	c->up = 1;
	c->last = now();
	return hello(c);
}

static int door = -1, port; // where peers connect to us

static void open_door(void) {
	for (int i = 0; i < 2; i++) {
		struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(i ? 0 : PORT) };
		socklen_t n = sizeof a;
		int on = 1;
		if ((door = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0)) < 0) return;
		setsockopt(door, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
		if (!bind(door, (struct sockaddr *)&a, sizeof a) && !listen(door, CALLERS) && !getsockname(door, (struct sockaddr *)&a, &n)) {
			port = ntohs(a.sin_port);
			return;
		}
		close(door);
		door = -1;
	}
}
static struct conn *room(void) {
	for (int i = CONNS; i < CONNS + CALLERS; i++) if (conns[i].fd < 0) return &conns[i];
	return NULL;
}
static void let_in(void) {
	struct sockaddr_in a;
	socklen_t n = sizeof a;
	struct conn *c = room();
	struct peer *p = NULL;
	int fd = accept(door, (struct sockaddr *)&a, &n);
	if (fd < 0) return;
	// what came from the same address before says if it's bad
	for (int i = 0; i < npeers && !p; i++) if (peers[i].came && !memcmp(peers[i].at.ip, &a.sin_addr, 4)) p = &peers[i];
	if (!p && npeers < PEERS) {
		p = &peers[npeers++];
		memcpy(p->at.ip, &a.sin_addr, 4);
		p->state = TRIED;
		p->came = 1;
	}
	if (!c || !p || p->state == BAD || fcntl(fd, F_SETFL, O_NONBLOCK)) {
		close(fd);
		return;
	}
	start(c, p, fd);
	c->up = 1;
}
// whether the file is here
static int with_peers(void) {
	long long t = now();
	for (struct conn *c = conns; c < conns + CONNS + CALLERS; c++) {
		if (c->fd >= 0 && t - c->last > QUIET) hang_up(c);
		for (int i = 0; c < conns + CONNS && c->fd < 0 && i < npeers; i++) if (peers[i].state == NEW) call(c, &peers[i]);
	}
	for (struct conn *c = conns; !from && c < conns + CONNS + CALLERS; c++) {
		if (c->fd < 0 || !c->open || c->nhas != pieces()) continue;
		from = c;
		c->last = t;
		here = next = waiting = 0;
		memset(have, 0, blocks);
		if (!ask_more(c)) hang_up(c);
	}
	if (here < blocks) return 0;
	if (is_good()) return 1;
	fputs("btget: a peer gave a bad file\n", stderr);
	here = 0;
	if (from) {
		from->peer->state = BAD;
		hang_up(from);
	}
	return 0;
}

// ---- DHT. What nodes say is in bencode: d KEY VALUE .. e, l VALUE .. e, i NUMBER e, or LENGTH:BYTES

// the string at p, whose length goes in n, or NULL
static const byte *string(const byte *p, const byte *end, size_t *n) {
	const byte *s = p;
	for (*n = 0; p < end && *p >= '0' && *p <= '9' && *n < 65536; p++) *n = *n * 10 + *p - '0';
	return p > s && p < end && *p == ':' && (size_t)(end - p - 1) >= *n ? p + 1 : NULL;
}
// what's after the value at p, or NULL
static const byte *after(const byte *p, const byte *end, int deep) {
	size_t n;
	if (p == end || deep > 8) return NULL;
	if (*p == 'd' || *p == 'l') {
		for (p++; p < end && *p != 'e';) if (!(p = after(p, end, deep + 1))) return NULL;
		return p < end ? p + 1 : NULL;
	}
	if (*p == 'i') return (p = memchr(p, 'e', end - p)) ? p + 1 : NULL;
	return (p = string(p, end, &n)) ? p + n : NULL;
}
// the value key has in the dict at p, or NULL
static const byte *value(const byte *p, const byte *end, const char *key) {
	size_t n;
	if (!p || p == end || *p != 'd') return NULL;
	for (p++; p < end && *p != 'e';) {
		const byte *k = string(p, end, &n);
		if (!k) return NULL;
		if (n == strlen(key) && !memcmp(k, key, n)) return k + n < end ? k + n : NULL;
		if (!(p = after(k + n, end, 0))) return NULL;
	}
	return NULL;
}

// those nearest to the infohash, nearest first. far is their id xor that
static struct node { byte far[20]; struct addr at; int asked; } nodes[NODES];
static int nnodes, udp;
static byte me[20], tag[4];

static void add_node(const byte *id, const byte *at) {
	byte far[20];
	int k = nnodes;
	if (!at[4] && !at[5]) return;
	for (int i = 0; i < 20; i++) far[i] = id[i] ^ hash[i];
	for (int i = 0; i < nnodes; i++) if (!memcmp(&nodes[i].at, at, 6)) return;
	while (k && memcmp(far, nodes[k - 1].far, 20) < 0) k--;
	if (k == NODES) return;
	if (nnodes < NODES) nnodes++;
	memmove(nodes + k + 1, nodes + k, (nnodes - 1 - k) * sizeof *nodes);
	memcpy(nodes[k].far, far, 20);
	memcpy(&nodes[k].at, at, 6);
	nodes[k].asked = 0;
}
static void ask_node(const struct addr *at) {
	// ro says we don't answer
	byte q[] = "d1:ad2:id20:....................9:info_hash20:....................e1:q9:get_peers2:roi1e1:t4:....1:y1:qe";
	struct sockaddr_in a;
	sockaddr_of(&a, at);
	memcpy(q + 12, me, 20);
	memcpy(q + 46, hash, 20);
	memcpy(q + 93, tag, 4);
	sendto(udp, q, sizeof q - 1, 0, (struct sockaddr *)&a, sizeof a);
}
static void hear_nodes(void) {
	static byte m[2048];
	ssize_t got;
	size_t n;
	while ((got = recv(udp, m, sizeof m, 0)) > 0) {
		const byte *end = m + got, *p = value(m, end, "t"), *r = value(m, end, "r");
		if (!p || !(p = string(p, end, &n)) || n != 4 || memcmp(p, tag, 4)) continue;
		if ((p = value(r, end, "nodes")) && (p = string(p, end, &n))) for (; n >= 26; n -= 26, p += 26) add_node(p, p + 20);
		if ((p = value(r, end, "values")) && *p == 'l')
			for (p++; p < end && (p = string(p, end, &n)); p += n) if (n == 6) add_peer(p);
	}
}

// ---- the rest

// the IPv4 addresses of HOST:PORT, for each to be given to f
static int look_up(const char *s, size_t n, void f(const byte *)) {
	char host[256], *port;
	struct addrinfo hints = { .ai_family = AF_INET, .ai_socktype = SOCK_STREAM }, *all;
	if (n >= sizeof host) return 0;
	memcpy(host, s, n);
	host[n] = 0;
	if (!(port = strrchr(host, ':'))) return 0;
	*port++ = 0;
	if (getaddrinfo(host, port, &hints, &all)) return 0;
	for (struct addrinfo *a = all; a; a = a->ai_next) {
		struct sockaddr_in *in = (struct sockaddr_in *)a->ai_addr;
		byte at[6];
		memcpy(at, &in->sin_addr, 4);
		memcpy(at + 4, &in->sin_port, 2);
		f(at);
	}
	freeaddrinfo(all);
	return 1;
}
static void ask_first(const byte *at) {
	struct addr a;
	memcpy(&a, at, 6);
	ask_node(&a);
}
static int told; // whether the local network was
static void tell(const byte *at) {
	char s[256], hex[41];
	struct sockaddr_in a;
	struct addr to;
	memcpy(&to, at, 6);
	sockaddr_of(&a, &to);
	for (int i = 0; i < 20; i++) snprintf(hex + 2 * i, 3, "%02x", hash[i]);
	int n = snprintf(s, sizeof s, "BT-SEARCH * HTTP/1.1\r\nHost: 239.192.152.143:6771\r\nPort: %d\r\nInfohash: %s\r\n\r\n\r\n", port, hex);
	told |= sendto(udp, s, n, 0, (struct sockaddr *)&a, sizeof a) == n;
}
static int from_hex(byte *out, const char *s) {
	for (int i = 0; i < 64; i++) {
		const char *digits = "0123456789abcdef", *d = s[i] ? strchr(digits, s[i]) : NULL;
		if (!d) return 0;
		out[i / 2] = out[i / 2] << 4 | (d - digits);
	}
	return 1;
}
static void usage(void) {
	fputs("usage: btget [-d HOST:PORT] [-l HOST:PORT] MAGNET SIZE ROOT\n", stderr);
	exit(2);
}

int main(int argc, char **argv) {
	static const char *usual[] = { "dht.libtorrent.org:25401", "router.bittorrent.com:6881", "dht.transmissionbt.com:6881", NULL }, *given[2];
	const char **first = usual, *local = "239.192.152.143:6771", *start = "magnet:?xt=urn:btmh:1220";
	char *end;
	int o;
	while ((o = getopt(argc, argv, "d:l:")) != -1) {
		if (o == 'd') *given = optarg, first = given;
		else if (o == 'l') local = optarg;
		else usage();
	}
	if (argc - optind != 3) usage();
	char *magnet = argv[optind], *digits = argv[optind + 1], *root = argv[optind + 2];
	if (strncmp(magnet, start, strlen(start)) || !from_hex(hash, magnet + strlen(start)) || !from_hex(want, root) || root[64]) usage();
	magnet += strlen(start) + 64;
	if (*magnet && *magnet != '&') usage();
	errno = 0;
	unsigned long n = strtoul(digits, &end, 10);
	if (*digits < '0' || *digits > '9' || *end || errno || !n || n > MOST) usage();
	size = n;
	blocks = (size + BLOCK - 1) / BLOCK;
	file = malloc(size);
	have = calloc(blocks, 1);
	if (!file || !have) die("no memory");
	signal(SIGPIPE, SIG_IGN);
	getentropy(me, sizeof me);
	getentropy(tag, sizeof tag);
	for (int i = 0; i < CONNS + CALLERS; i++) conns[i].fd = -1;
	for (char *s = magnet; (s = strstr(s, "&x.pe=")); ) {
		s += 6;
		look_up(s, strcspn(s, "&"), add_peer);
	}
	udp = socket(AF_INET, SOCK_DGRAM | SOCK_NONBLOCK, 0);
	if (udp < 0) die(strerror(errno));
	open_door();

	long long asked = 0, again = 0, tell_at = 0, moved = now();
	size_t had = 0;
	for (;;) {
		long long t = now();
		if (!from && port && t >= tell_at) {
			tell_at = t + TELL;
			look_up(local, strlen(local), tell);
		}
		if (!from && t >= again) {
			// from the start, as packets get lost & peers come & go
			int found = 0;
			again = t + AGAIN;
			for (const char **d = first; *d; d++) found |= look_up(*d, strlen(*d), ask_first);
			if (!found && !npeers && !nnodes && !told) die("can't look up any DHT node. Is there a network?");
			for (int i = 0; i < nnodes; i++) nodes[i].asked = 0;
			for (int i = 0; i < npeers; i++) {
				int in_use = peers[i].state == BAD || peers[i].came;
				for (int k = 0; k < CONNS; k++) in_use |= conns[k].fd >= 0 && conns[k].peer == &peers[i];
				if (!in_use) peers[i].state = NEW;
			}
		}
		if (!from && t >= asked + STEP) {
			asked = t;
			for (int i = 0, k = 0; i < nnodes && k < 8; i++) {
				if (nodes[i].asked) continue;
				nodes[i].asked = 1;
				ask_node(&nodes[i].at);
				k++;
			}
		}
		if (with_peers()) break;
		if (here > had) moved = t;
		had = here;
		if (t - moved > GIVEUP) die(npeers ? "no peer gave the file" : "no peers were found");

		struct pollfd fds[CONNS + CALLERS + 2] = { { .fd = udp, .events = POLLIN }, { .fd = room() ? door : -1, .events = POLLIN } };
		for (int i = 0; i < CONNS + CALLERS; i++) {
			fds[i + 2].fd = conns[i].fd;
			fds[i + 2].events = conns[i].up ? POLLIN : POLLOUT;
		}
		if (poll(fds, CONNS + CALLERS + 2, STEP) < 0 && errno != EINTR) die(strerror(errno));
		if (fds[0].revents) hear_nodes();
		for (int i = 0; i < CONNS + CALLERS; i++) {
			struct conn *c = &conns[i];
			if (c->fd >= 0 && fds[i + 2].revents && !(c->up ? listen_to(c) : greet(c))) hang_up(c);
		}
		// after the others, as what poll said is about those that were there then
		if (fds[1].revents) let_in();
	}
	if (fwrite(file, 1, size, stdout) != size || fflush(stdout)) die("can't write it");
	return 0;
}
