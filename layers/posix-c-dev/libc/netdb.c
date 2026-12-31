// Names of hosts, services, protocols & networks, from files in /etc, & of hosts from DNS
#include "wax.h"
#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

enum { WORDS = 35 };
typedef struct { const char *path; FILE *f; int stay; char *line; size_t room; char *w[WORDS + 1]; } Db;

// The next line with 2 words or more, or NULL. A NULL comes after its words
static char **next(Db *d) {
	if (!d->f && !(d->f = fopen(d->path, "re"))) return NULL;
	while (getline(&d->line, &d->room, d->f) > 0) {
		int n = 0;
		char *s = d->line;
		s[strcspn(s, "#\n")] = 0;
		while (n < WORDS && *(s += strspn(s, " \t\r"))) {
			d->w[n++] = s;
			s += strcspn(s, " \t\r");
			if (*s) *s++ = 0;
		}
		d->w[n] = NULL;
		if (n > 1) return d->w;
	}
	return NULL;
}
static void shut(Db *d) {
	if (d->f) fclose(d->f);
	d->f = NULL;
	d->stay = 0;
}
static void set(Db *d, int stay) {
	if (d->f) rewind(d->f);
	d->stay = stay;
}
// a lookup starts with set(d, d->stay), & ends with this
static void done(Db *d) { if (!d->stay) shut(d); }
static int among(char **v, const char *s) {
	while (*v && strcmp(*v, s)) v++;
	return *v != NULL;
}

// ---- services: http 80/tcp www

static Db servs = { "/etc/services" };
static struct servent *serv(Db *d, struct servent *e) {
	char **w, *s;
	while ((w = next(d))) if ((s = strchr(w[1], '/'))) {
		*s = 0;
		*e = (struct servent){ w[0], w + 2, htons(atoi(w[1])), s + 1 };
		return e;
	}
	return NULL;
}
struct servent *getservent(void) { static struct servent e; return serv(&servs, &e); }
void setservent(int stay) { set(&servs, stay); }
void endservent(void) { shut(&servs); }
// by name, or by port when that's NULL
static struct servent *serv1(Db *d, struct servent *e, const char *name, int port, const char *proto) {
	set(d, d->stay);
	do e = serv(d, e);
	while (e && ((proto && strcmp(e->s_proto, proto)) || (name ? strcmp(e->s_name, name) && !among(e->s_aliases, name) : e->s_port != port)));
	done(d);
	return e;
}
struct servent *getservbyname(const char *name, const char *proto) { static struct servent e; return serv1(&servs, &e, name, 0, proto); }
struct servent *getservbyport(int port, const char *proto) { static struct servent e; return serv1(&servs, &e, NULL, port, proto); }

// ---- protocols: tcp 6 TCP

static Db protos = { "/etc/protocols" };
struct protoent *getprotoent(void) {
	static struct protoent e;
	char **w = next(&protos);
	if (!w) return NULL;
	e = (struct protoent){ w[0], w + 2, atoi(w[1]) };
	return &e;
}
void setprotoent(int stay) { set(&protos, stay); }
void endprotoent(void) { shut(&protos); }
static struct protoent *proto1(const char *name, int n) {
	struct protoent *e;
	set(&protos, protos.stay);
	do e = getprotoent();
	while (e && (name ? strcmp(e->p_name, name) && !among(e->p_aliases, name) : e->p_proto != n));
	done(&protos);
	return e;
}
struct protoent *getprotobyname(const char *name) { return proto1(name, 0); }
struct protoent *getprotobynumber(int n) { return proto1(NULL, n); }

// ---- networks: loopback 127.0.0.0

static Db nets = { "/etc/networks" };
struct netent *getnetent(void) {
	static struct netent e;
	char **w = next(&nets), *s;
	if (!w) return NULL;
	uint32_t v = 0;
	s = w[1];
	// numbers left out at the end are 0
	for (int i = 0; i < 4; i++) {
		v = v << 8 | (*s ? strtoul(s, &s, 10) & 255 : 0);
		if (*s == '.') s++;
	}
	e = (struct netent){ w[0], w + 2, AF_INET, v };
	return &e;
}
void setnetent(int stay) { set(&nets, stay); }
void endnetent(void) { shut(&nets); }
static struct netent *net1(const char *name, uint32_t n, int type) {
	struct netent *e;
	set(&nets, nets.stay);
	do e = getnetent();
	while (e && (name ? strcmp(e->n_name, name) && !among(e->n_aliases, name) : e->n_net != n || e->n_addrtype != type));
	done(&nets);
	return e;
}
struct netent *getnetbyname(const char *name) { return net1(name, 0, 0); }
struct netent *getnetbyaddr(uint32_t n, int type) { return net1(NULL, n, type); }

// ---- hosts: 127.0.0.1 localhost

typedef struct { int family; unsigned char a[16]; } Host;
static int len(int family) { return family == AF_INET ? 4 : 16; }
// an address as text. Gives 0 if it isn't one
static int number(const char *s, Host *h) {
	return inet_pton(h->family = AF_INET, s, h->a) == 1 || inet_pton(h->family = AF_INET6, s, h->a) == 1;
}
// the next line with a valid address, whose names are from the second word on
static char **host(Db *d, Host *h) {
	char **w;
	while ((w = next(d)) && !number(w[0], h)) ;
	return w;
}
static Db hosts = { "/etc/hosts" };
struct hostent *gethostent(void) {
	static struct hostent e;
	static Host h;
	static char *list[2];
	char **w = host(&hosts, &h);
	if (!w) return NULL;
	list[0] = (char *)h.a;
	e = (struct hostent){ w[1], w + 2, h.family, len(h.family), list };
	return &e;
}
void sethostent(int stay) { set(&hosts, stay); }
void endhostent(void) { shut(&hosts); }

// these don't share the open file of those above
static void quit(Db *d) {
	shut(d);
	free(d->line);
}
// localhost is always there
static const Host local4 = { AF_INET, { 127, 0, 0, 1 } }, local6 = { AF_INET6, { [15] = 1 } };

typedef struct { Host *v; int n; char *canon; } Found;
static int add(Found *f, const Host *h) {
	Host *v = realloc(f->v, (f->n + 1) * sizeof *v);
	if (!v) return EAI_MEMORY;
	f->v = v;
	v[f->n++] = *h;
	return 0;
}
static int islocal(const char *name) {
	size_t n = strlen(name);
	return !strcasecmp(name, "localhost") || (n > 10 && !strcasecmp(name + n - 10, ".localhost"));
}
static int find(Found *f, const char *name) {
	Db d = { "/etc/hosts" };
	Host h;
	char **w;
	int e = 0;
	while (!e && (w = host(&d, &h))) {
		char **k = w + 1;
		while (*k && strcasecmp(*k, name)) k++;
		if (!*k) continue;
		if (!f->canon && !(f->canon = strdup(w[1]))) e = EAI_MEMORY;
		else e = add(f, &h);
	}
	if (!e && !d.f && errno != ENOENT) e = EAI_SYSTEM;
	quit(&d);
	if (!e && !f->n && islocal(name)) {
		e = add(f, &local4);
		if (!e) e = add(f, &local6);
	}
	return e ? e : f->n ? 0 : EAI_NONAME;
}

static const struct { int type, proto; const char *name; } kinds[] = { { SOCK_STREAM, IPPROTO_TCP, "tcp" }, { SOCK_DGRAM, IPPROTO_UDP, "udp" } };
enum { KINDS = 2 };
// the port of a service for each kind of socket, in network order, or -1
static int ports(const char *s, const struct addrinfo *h, int *port) {
	int some = 0, digits = !s || (*s && !s[strspn(s, "0123456789")]);
	unsigned long n = s && digits ? strtoul(s, NULL, 10) : 0;
	for (int i = 0; i < KINDS; i++) {
		port[i] = -1;
		if ((h->ai_socktype && h->ai_socktype != kinds[i].type) || (h->ai_protocol && h->ai_protocol != kinds[i].proto)) continue;
		some = 1;
		if (digits) { if (n < 65536) port[i] = htons(n); }
		else if (!(h->ai_flags & AI_NUMERICSERV)) {
			Db d = { "/etc/services" };
			struct servent e;
			if (serv1(&d, &e, s, 0, kinds[i].name)) port[i] = e.s_port;
			quit(&d);
		}
	}
	if (!some) return EAI_SOCKTYPE;
	if (port[0] >= 0 || port[1] >= 0) return 0;
	return !digits && h->ai_flags & AI_NUMERICSERV ? EAI_NONAME : EAI_SERVICE;
}

// Each has all it points to in its own block
typedef struct { struct addrinfo i; struct sockaddr_storage a; char name[]; } Info;
static struct addrinfo *info(const Host *h, int kind, int port, const char *name) {
	Info *p = calloc(1, sizeof *p + (name ? strlen(name) + 1 : 0));
	if (!p) return NULL;
	p->i = (struct addrinfo){ .ai_family = h->family, .ai_socktype = kinds[kind].type, .ai_protocol = kinds[kind].proto, .ai_addr = (struct sockaddr *)&p->a };
	if (name) p->i.ai_canonname = strcpy(p->name, name);
	if (h->family == AF_INET) {
		struct sockaddr_in *s = (struct sockaddr_in *)&p->a;
		s->sin_family = AF_INET;
		s->sin_port = port;
		memcpy(&s->sin_addr, h->a, 4);
		p->i.ai_addrlen = sizeof *s;
	} else {
		struct sockaddr_in6 *s = (struct sockaddr_in6 *)&p->a;
		s->sin6_family = AF_INET6;
		s->sin6_port = port;
		memcpy(&s->sin6_addr, h->a, 16);
		p->i.ai_addrlen = sizeof *s;
	}
	return &p->i;
}
void freeaddrinfo(struct addrinfo *a) {
	while (a) {
		struct addrinfo *n = a->ai_next;
		free(a);
		a = n;
	}
}
static void map(Host *h) {
	memmove(h->a + 12, h->a, 4);
	memset(h->a, 0, 10);
	h->a[10] = h->a[11] = 255;
	h->family = AF_INET6;
}
static int resolve(Found *f, const char *name, int four, int six);
static int reach(const Host *h);
static int getaddrinfo1(const char *restrict node, const char *restrict service, const struct addrinfo *restrict hints, struct addrinfo **restrict out) {
	static const struct addrinfo none;
	const struct addrinfo *h = hints ? hints : &none;
	int fl = h->ai_flags, family = h->ai_family, port[KINDS], e;
	Found f = {0};
	Host one;
	if (fl & ~(AI_PASSIVE | AI_CANONNAME | AI_NUMERICHOST | AI_NUMERICSERV | AI_V4MAPPED | AI_ALL | AI_ADDRCONFIG)) return EAI_BADFLAGS;
	if (!node && !service) return EAI_NONAME;
	if (family != AF_UNSPEC && family != AF_INET && family != AF_INET6) return EAI_FAMILY;
	if ((e = ports(service, h, port))) return e;
	if (!node) {
		Host a4 = local4, a6 = local6;
		if (fl & AI_PASSIVE) a4.a[0] = a4.a[3] = a6.a[15] = 0;
		e = add(&f, &a4);
		if (!e) e = add(&f, &a6);
	} else if (number(node, &one)) e = add(&f, &one);
	else if (fl & AI_NUMERICHOST) e = EAI_NONAME;
	else if ((e = find(&f, node)) == EAI_NONAME) {
		e = resolve(&f, node, family != AF_INET6 || fl & AI_V4MAPPED, family != AF_INET);
		// IPv6 comes first in f. If there's no way to it, it's last, or left out if it's not wanted then
		int k = 0;
		while (k < f.n && f.v[k].family == AF_INET6) k++;
		if (!e && k && k < f.n && !reach(f.v)) {
			if (fl & AI_ADDRCONFIG) memmove(f.v, f.v + k, (f.n -= k) * sizeof *f.v);
			else while (k--) {
				Host h6 = *f.v;
				memmove(f.v, f.v + 1, (f.n - 1) * sizeof *f.v);
				f.v[f.n - 1] = h6;
			}
		}
	}
	// which of them are of the right family, or can be made so
	int six = 0, n = 0;
	for (int i = 0; i < f.n; i++) six |= f.v[i].family == AF_INET6;
	int mapped = node && family == AF_INET6 && fl & AI_V4MAPPED && (!six || fl & AI_ALL);
	for (int i = 0; i < f.n; i++) {
		if (mapped && f.v[i].family == AF_INET) map(f.v + i);
		if (family == AF_UNSPEC || f.v[i].family == family) f.v[n++] = f.v[i];
	}
	if (!e && !n) e = EAI_NONAME;
	struct addrinfo *first = NULL, **end = &first;
	const char *canon = node && fl & AI_CANONNAME ? f.canon ? f.canon : node : NULL;
	for (int i = 0; i < n; i++) for (int k = 0; k < KINDS && !e; k++) if (port[k] >= 0) {
		if (!(*end = info(f.v + i, k, port[k], first ? NULL : canon))) e = EAI_MEMORY;
		else end = &(*end)->ai_next;
	}
	free(f.v);
	free(f.canon);
	if (e) freeaddrinfo(first);
	else *out = first;
	return e;
}
int getaddrinfo(const char *restrict node, const char *restrict service, const struct addrinfo *restrict hints, struct addrinfo **restrict out) { WHOLE(int, getaddrinfo1(node, service, hints, out)); }

// ---- DNS, for names that aren't in there

enum { A = 1, CNAME = 5, PTR = 12, AAAA = 28, SERVERS = 3, NAME = 256, HEAD = 12, UDP = 512 };
typedef struct { struct sockaddr_storage at[SERVERS]; socklen_t len[SERVERS]; int n, ndots, ms, tries; char *search; } Conf;
typedef struct { unsigned char q[HEAD + NAME + 4], *a; int qn, an; } Ask;

static void server(Conf *c, const char *s) {
	struct addrinfo h = { .ai_flags = AI_NUMERICHOST | AI_NUMERICSERV, .ai_socktype = SOCK_DGRAM }, *a;
	if (c->n == SERVERS || getaddrinfo(s, "53", &h, &a)) return;
	memcpy(&c->at[c->n], a->ai_addr, a->ai_addrlen);
	c->len[c->n++] = a->ai_addrlen;
	freeaddrinfo(a);
}
static int conf(Conf *c) {
	Db d = { "/etc/resolv.conf" };
	char **w;
	int e = 0;
	*c = (Conf){ .ndots = 1, .ms = 5000, .tries = 2 };
	while (!e && (w = next(&d))) {
		if (!strcmp(w[0], "nameserver")) server(c, w[1]);
		else if (!strcmp(w[0], "search") || !strcmp(w[0], "domain")) {
			// all of them, each with a 0 after it & one more at the end
			size_t n = 1;
			for (char **s = w + 1; *s; s++) n += strlen(*s) + 1;
			free(c->search);
			char *p = c->search = malloc(n);
			if (!p) e = EAI_MEMORY;
			else {
				for (char **s = w + 1; *s; s++) p = stpcpy(p, *s) + 1;
				*p = 0;
			}
		} else if (!strcmp(w[0], "options")) for (char **s = w + 1; *s; s++) {
			if (!strncmp(*s, "ndots:", 6)) c->ndots = atoi(*s + 6);
			if (!strncmp(*s, "timeout:", 8) && atoi(*s + 8) > 0) c->ms = atoi(*s + 8) > 30 ? 30000 : atoi(*s + 8) * 1000;
			if (!strncmp(*s, "attempts:", 9) && atoi(*s + 9) > 0) c->tries = atoi(*s + 9) > 5 ? 5 : atoi(*s + 9);
		}
	}
	quit(&d);
	// with none there, those of the computer we are on
	char b[500], *s = b, *end;
	int k;
	if (!c->n && !__wax_nameservers(b, sizeof b, &k)) for (; (end = memchr(s, 10, b + k - s)); s = end + 1) {
		*end = 0;
		server(c, s);
	}
	return e;
}
// Makes a question. Gives 0 if that can't be a name
static int question(Ask *k, const char *name, int type) {
	unsigned char *p = k->q + HEAD;
	memset(k, 0, sizeof *k);
	if (getentropy(k->q, 2)) return 0;
	k->q[2] = 1; // it may ask others
	k->q[5] = 1;
	if (strlen(name) > NAME - 3) return 0;
	while (*name) {
		size_t n = strcspn(name, ".");
		if (!n || n > 63) return 0;
		*p++ = n;
		memcpy(p, name, n);
		p += n;
		name += n;
		if (*name) name++;
	}
	*p++ = 0;
	*p++ = 0;
	*p++ = type;
	*p++ = 0;
	*p++ = 1;
	k->qn = p - k->q;
	return 1;
}
static int now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
static int answers(const Ask *k, const unsigned char *b, int n) {
	return n >= k->qn && b[0] == k->q[0] && b[1] == k->q[1] && b[2] & 0x80 && !memcmp(b + 4, k->q + 4, 2) && !memcmp(b + HEAD, k->q + HEAD, k->qn - HEAD);
}
// waits for events on fd till a time. Gives 0 if it's over
static int till(int fd, int ev, int end) {
	struct pollfd p = { fd, ev };
	int ms, n;
	do ms = end - now();
	while (ms > 0 && (n = poll(&p, 1, ms)) < 0 && errno == EINTR);
	return ms > 0 && n > 0;
}
static int whole(int fd, unsigned char *b, int n, int end) {
	while (n > 0) {
		if (!till(fd, POLLIN, end)) return 0;
		int k = read(fd, b, n);
		if (k <= 0 && (!k || errno != EAGAIN)) return 0;
		if (k > 0) { b += k; n -= k; }
	}
	return 1;
}
// asks by TCP, which has room for all of the answer
static void ask_tcp(const Conf *c, int i, Ask *k, int end) {
	int fd = socket(c->at[i].ss_family, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0), e, n;
	socklen_t len = sizeof e;
	unsigned char b[2 + sizeof k->q], *a;
	if (fd < 0) return;
	b[0] = k->qn >> 8;
	b[1] = k->qn;
	memcpy(b + 2, k->q, k->qn);
	if ((!connect(fd, (struct sockaddr *)&c->at[i], c->len[i]) || errno == EINPROGRESS) && till(fd, POLLOUT, end)
		&& !getsockopt(fd, SOL_SOCKET, SO_ERROR, &e, &len) && !e
		&& send(fd, b, k->qn + 2, MSG_NOSIGNAL) == k->qn + 2 && whole(fd, b, 2, end)
		&& (a = malloc(n = b[0] << 8 | b[1]))) {
		if (whole(fd, a, n, end) && answers(k, a, n)) { free(k->a); k->a = a; k->an = n; }
		else free(a);
	}
	__close(fd);
}
// Has n questions answered. Each server gets them at once, & the next one those it didn't answer. Gives 0, or an EAI_
static int ask1(const Conf *c, Ask *k, int n) {
	int left = n, e = EAI_AGAIN;
	unsigned char b[UDP];
	for (int t = 0; t < c->tries * c->n && left; t++) {
		int i = t % c->n, end = now() + c->ms, wait = left;
		// connected, so that only this server can answer
		int fd = socket(c->at[i].ss_family, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
		if (fd < 0) continue;
		if (!connect(fd, (struct sockaddr *)&c->at[i], c->len[i])) {
			for (int j = 0; j < n; j++) if (!k[j].a) send(fd, k[j].q, k[j].qn, 0);
			while (wait && till(fd, POLLIN, end)) {
				int r = recv(fd, b, sizeof b, 0), j = 0;
				if (r < 0 && errno != EAGAIN) break;
				while (j < n && (k[j].a || !answers(k + j, b, r))) j++;
				if (j == n) continue;
				wait--;
				// it's there, or there's no such name. All else is the server's trouble
				int code = b[3] & 15;
				if (code && code != 3) { if (code != 2) e = EAI_FAIL; continue; }
				if (!(k[j].a = malloc(r))) { __close(fd); return EAI_MEMORY; }
				memcpy(k[j].a, b, k[j].an = r);
				if (b[2] & 2) ask_tcp(c, i, k + j, end);
				left--;
			}
		}
		__close(fd);
	}
	return left ? e : 0;
}
static int ask(const Conf *c, Ask *k, int n) { WHOLE(int, ask1(c, k, n)); }
// Puts the name at i of an answer in to, which has room for NAME. Gives where it ends, or 0 if it's not right
static int spell(const Ask *k, int i, char *to) {
	int end = 0, n = 0;
	for (int jumps = 0; i < k->an; ) {
		int c = k->a[i++];
		if (c >= 0xc0) {
			if (i >= k->an || ++jumps > 100) return 0;
			if (!end) end = i + 1;
			i = (c & 63) << 8 | k->a[i];
			continue;
		}
		if (!c) {
			to[n ? n - 1 : 0] = 0;
			return end ? end : i;
		}
		if (c > 63 || i + c > k->an || n + c + 1 >= NAME) return 0;
		while (c--) {
			int x = k->a[i++];
			if (x <= ' ' || x >= 127 || x == '.') return 0;
			to[n++] = x;
		}
		to[n++] = '.';
	}
	return 0;
}
// Adds the addresses in an answer, or what name a PTR has. name is what was asked for, & then its real name
static int gather(const Ask *k, char *name, Found *f) {
	int many = k->a[6] << 8 | k->a[7], i = k->qn, some = 0;
	char s[NAME];
	while (many-- > 0 && (i = spell(k, i, s)) && i + 10 <= k->an) {
		const unsigned char *p = k->a + i;
		int type = p[0] << 8 | p[1], n = p[8] << 8 | p[9], at = i + 10;
		i = at + n;
		if (i > k->an) break;
		if (p[2] || p[3] != 1 || strcasecmp(s, name)) continue;
		if (type == CNAME || type == PTR) {
			if (!spell(k, at, name)) return EAI_FAIL;
			if (type == PTR) return 0;
		} else if (type == k->q[k->qn - 3] && n == (type == A ? 4 : 16)) {
			Host h = { type == A ? AF_INET : AF_INET6 };
			memcpy(h.a, k->a + at, n);
			if (add(f, &h)) return EAI_MEMORY;
			some = 1;
		}
	}
	return some ? 0 : EAI_NONAME;
}
// whether there's a way to an address. Nothing is sent
static int reach(const Host *h) {
	struct addrinfo *a = info(h, 1, htons(53), NULL);
	int fd = a ? socket(h->family, SOCK_DGRAM | SOCK_CLOEXEC, 0) : -1, ok = fd >= 0 && !connect(fd, a->ai_addr, a->ai_addrlen);
	if (fd >= 0) __close(fd);
	free(a);
	return ok;
}
// asks for one whole name
static int resolve1(const Conf *c, Found *f, const char *name, int four, int six) {
	Ask k[2];
	int n = 0, e, e1 = EAI_NONAME;
	char s[NAME];
	if (six && !question(&k[n++], name, AAAA)) return EAI_NONAME;
	if (four && !question(&k[n++], name, A)) return EAI_NONAME;
	e = ask(c, k, n);
	for (int i = 0; i < n && !e; i++) {
		strcpy(s, name);
		e = gather(k + i, s, f);
		if (e == EAI_NONAME) e = 0;
		else if (!e) {
			if (!f->canon && !(f->canon = strdup(s))) e = EAI_MEMORY;
			e1 = 0;
		}
	}
	for (int i = 0; i < n; i++) free(k[i].a);
	return e ? e : e1;
}
static int resolve(Found *f, const char *name, int four, int six) {
	Conf c;
	size_t n = strlen(name);
	int e = conf(&c), dots = 0;
	char s[NAME];
	if (!e && (!n || n >= NAME)) e = EAI_NONAME;
	if (!e && !c.n) e = EAI_AGAIN;
	if (!e) {
		for (const char *p = name; *p; p++) dots += *p == '.';
		int as_is = name[n - 1] == '.';
		e = EAI_NONAME;
		if (!as_is && dots < c.ndots && c.search) for (char *d = c.search; *d && e == EAI_NONAME; d += strlen(d) + 1)
			if (snprintf(s, sizeof s, "%s.%s", name, d) < (int)sizeof s) e = resolve1(&c, f, s, four, six);
		if (e == EAI_NONAME) {
			strcpy(s, name);
			if (as_is) s[n - 1] = 0;
			e = resolve1(&c, f, s, four, six);
		}
	}
	free(c.search);
	return e;
}
// the name of an address
static int reverse(const Host *h, char *name) {
	Conf c;
	Ask k;
	char s[NAME], *p = s;
	int e = conf(&c);
	if (!e && !c.n) e = EAI_NONAME;
	if (!e) {
		if (h->family == AF_INET) snprintf(s, sizeof s, "%d.%d.%d.%d.in-addr.arpa", h->a[3], h->a[2], h->a[1], h->a[0]);
		else {
			for (int i = 15; i >= 0; i--) p += snprintf(p, s + sizeof s - p, "%x.%x.", h->a[i] & 15, h->a[i] >> 4);
			strcpy(p, "ip6.arpa");
		}
		e = question(&k, s, PTR) ? ask(&c, &k, 1) : EAI_FAIL;
		if (!e) e = gather(&k, s, NULL);
		if (!e) strcpy(name, s);
		free(k.a);
	}
	free(c.search);
	return e;
}

static int text(char *to, socklen_t room, const char *s) { return strlcpy(to, s, room) >= room ? EAI_OVERFLOW : 0; }
int getnameinfo(const struct sockaddr *restrict a, socklen_t n, char *restrict node, socklen_t nodelen, char *restrict service, socklen_t servlen, int fl) {
	Host h;
	int port, e = 0;
	unsigned scope = 0;
	char b[INET6_ADDRSTRLEN + 11], dns[NAME];
	if (fl & ~(NI_NOFQDN | NI_NUMERICHOST | NI_NAMEREQD | NI_NUMERICSERV | NI_NUMERICSCOPE | NI_DGRAM)) return EAI_BADFLAGS;
	if (n < sizeof(sa_family_t)) return EAI_FAMILY;
	h.family = a->sa_family;
	if (h.family == AF_INET && n >= sizeof(struct sockaddr_in)) {
		const struct sockaddr_in *s = (const struct sockaddr_in *)a;
		memcpy(h.a, &s->sin_addr, 4);
		port = s->sin_port;
	} else if (h.family == AF_INET6 && n >= sizeof(struct sockaddr_in6)) {
		const struct sockaddr_in6 *s = (const struct sockaddr_in6 *)a;
		memcpy(h.a, &s->sin6_addr, 16);
		port = s->sin6_port;
		scope = s->sin6_scope_id;
	} else return EAI_FAMILY;
	if (!nodelen) node = NULL;
	if (!servlen) service = NULL;
	if (!node && !service) return EAI_NONAME;
	if (node) {
		Db d = { "/etc/hosts" };
		Host look = h, at;
		const struct in6_addr *six = (const struct in6_addr *)h.a;
		char *name = NULL;
		char **w;
		inet_ntop(h.family, h.a, b, sizeof b);
		if (scope) snprintf(b + strlen(b), sizeof b - strlen(b), "%%%u", scope);
		if (h.family == AF_INET6 && (IN6_IS_ADDR_V4MAPPED(six) || IN6_IS_ADDR_V4COMPAT(six))) {
			look.family = AF_INET;
			memcpy(look.a, h.a + 12, 4);
		}
		if (!(fl & NI_NUMERICHOST) && !(h.family == AF_INET6 && IN6_IS_ADDR_UNSPECIFIED(six))) {
			while (!name && (w = host(&d, &at))) if (at.family == look.family && !memcmp(at.a, look.a, len(at.family))) name = w[1];
			const Host *l = look.family == AF_INET ? &local4 : &local6;
			int us = !memcmp(l->a, look.a, len(look.family));
			// only what's before the first dot
			if (name && us && fl & NI_NOFQDN) name[strcspn(name, ".")] = 0;
			if (!name && us) name = "localhost";
			if (!name && !(e = reverse(&look, dns))) name = dns;
		}
		// the number does as well, unless it has to be a name
		e = !name && fl & NI_NAMEREQD ? e ? e : EAI_NONAME : text(node, nodelen, name ? name : b);
		quit(&d);
	}
	if (service && !e) {
		Db d = { "/etc/services" };
		struct servent s;
		snprintf(b, sizeof b, "%d", ntohs(port));
		int named = !(fl & NI_NUMERICSERV) && serv1(&d, &s, NULL, port, fl & NI_DGRAM ? "udp" : "tcp");
		e = text(service, servlen, named ? s.s_name : b);
		quit(&d);
	}
	return e;
}

const char *gai_strerror(int e) {
	switch (e) {
	case 0: return "Success";
	case EAI_AGAIN: return "The name can't be looked up now";
	case EAI_BADFLAGS: return "Invalid flags";
	case EAI_FAIL: return "Looking up the name failed";
	case EAI_FAMILY: return "Address family not supported";
	case EAI_MEMORY: return "Out of memory";
	case EAI_NONAME: return "Unknown name";
	case EAI_SERVICE: return "Unknown service for this type of socket";
	case EAI_SOCKTYPE: return "Socket type not supported";
	case EAI_SYSTEM: return "System error";
	case EAI_OVERFLOW: return "Result too long";
	}
	return "Unknown error";
}
