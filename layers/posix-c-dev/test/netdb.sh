# names of hosts & services
cat >t.c <<'X'
#include <arpa/inet.h>
#include <errno.h>
#include <net/if.h>
#include <netdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static char b[500];
// what getaddrinfo gives, as text
static const char *look(const char *node, const char *serv, int family, int type, int proto, int fl) {
	struct addrinfo h = { .ai_flags = fl, .ai_family = family, .ai_socktype = type, .ai_protocol = proto }, *a;
	int e = getaddrinfo(node, serv, &h, &a);
	if (e) {
		snprintf(b, sizeof b, "%s", e == EAI_NONAME ? "NONAME" : e == EAI_SERVICE ? "SERVICE" : e == EAI_FAMILY ? "FAMILY" : e == EAI_BADFLAGS ? "BADFLAGS" : e == EAI_SOCKTYPE ? "SOCKTYPE" : gai_strerror(e));
		return b;
	}
	*b = 0;
	for (struct addrinfo *i = a; i; i = i->ai_next) {
		char n[60], s[10];
		if (getnameinfo(i->ai_addr, i->ai_addrlen, n, sizeof n, s, sizeof s, NI_NUMERICHOST | NI_NUMERICSERV)) return "bad";
		if (i->ai_addr->sa_family != i->ai_family) return "bad";
		snprintf(b + strlen(b), sizeof b - strlen(b), "%s%s %s %s", i == a ? "" : ", ", n, s, i->ai_socktype == SOCK_STREAM && i->ai_protocol == IPPROTO_TCP ? "tcp" : i->ai_socktype == SOCK_DGRAM && i->ai_protocol == IPPROTO_UDP ? "udp" : "?");
		// it can be there unasked
		if (fl & AI_CANONNAME && i->ai_canonname) snprintf(b + strlen(b), sizeof b - strlen(b), " (%s)", i->ai_canonname);
	}
	// a part of the list can go by itself
	struct addrinfo *rest = a->ai_next;
	a->ai_next = NULL;
	if (rest) freeaddrinfo(rest);
	freeaddrinfo(a);
	return b;
}
#define LOOK(want, ...) do { const char *g = look(__VA_ARGS__); if (strcmp(g, want)) { printf("line %d: %s, not %s\n", __LINE__, g, want); bad = 1; } } while (0)
enum { S = SOCK_STREAM, D = SOCK_DGRAM };
static int names(const char *ip, int port, char *n, int nn, char *s, int sn, int fl) {
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(port) };
	struct sockaddr_in6 a6 = { .sin6_family = AF_INET6, .sin6_port = htons(port) };
	if (inet_pton(AF_INET, ip, &a.sin_addr) == 1) return getnameinfo((struct sockaddr *)&a, sizeof a, n, nn, s, sn, fl);
	inet_pton(AF_INET6, ip, &a6.sin6_addr);
	return getnameinfo((struct sockaddr *)&a6, sizeof a6, n, nn, s, sn, fl);
}
int main(void) {
	LOOK("127.0.0.1 80 tcp", "127.0.0.1", "80", AF_UNSPEC, S, 0, 0);
	LOOK("1.2.3.4 0 tcp, 1.2.3.4 0 udp", "1.2.3.4", NULL, AF_INET, 0, 0, AI_NUMERICHOST);
	LOOK("1.2.3.4 80 udp", "1.2.3.4", "80", AF_INET, 0, IPPROTO_UDP, AI_NUMERICSERV);
	LOOK("::1 443 tcp", "::1", "https", AF_UNSPEC, S, 0, 0);
	LOOK("127.0.0.1 80 tcp", "localhost", "http", AF_INET, S, 0, 0);
	LOOK("127.0.0.1 80 tcp", "LocalHost", "www", AF_INET, S, 0, 0);
	LOOK("127.0.0.1 53 udp", "localhost", "domain", AF_INET, D, 0, 0);
	LOOK("0.0.0.0 80 tcp", NULL, "80", AF_INET, S, 0, AI_PASSIVE);
	LOOK(":: 80 tcp", NULL, "80", AF_INET6, S, 0, AI_PASSIVE);
	LOOK("127.0.0.1 80 tcp", NULL, "80", AF_INET, S, 0, 0);
	LOOK("::1 80 tcp", NULL, "80", AF_INET6, S, 0, 0);
	LOOK("127.0.0.1 80 tcp", "127.0.0.1", "80", AF_INET, S, 0, AI_PASSIVE);
	LOOK("::ffff:1.2.3.4 80 tcp", "1.2.3.4", "80", AF_INET6, S, 0, AI_V4MAPPED);
	LOOK("127.0.0.1 0 tcp (localhost)", "localhost", NULL, AF_INET, S, 0, AI_CANONNAME);
	LOOK("NONAME", "localhost", "80", AF_INET, S, 0, AI_NUMERICHOST);
	LOOK("NONAME", "127.0.0.1", "http", AF_INET, S, 0, AI_NUMERICSERV);
	LOOK("NONAME", NULL, NULL, AF_INET, S, 0, 0);
	LOOK("SERVICE", "127.0.0.1", "nothing-like-it", AF_INET, S, 0, 0);
	LOOK("FAMILY", "127.0.0.1", "80", 99, S, 0, 0);
	LOOK("SOCKTYPE", "127.0.0.1", "80", AF_INET, 99, 0, 0);
	LOOK("BADFLAGS", "127.0.0.1", "80", AF_INET, S, 0, 0x10000000);
	struct addrinfo *a;
	T(!getaddrinfo("127.0.0.1", "80", NULL, &a) && a);
	freeaddrinfo(a);

	char n[60], s[20];
	T(!names("127.0.0.1", 80, n, sizeof n, s, sizeof s, 0) && !strcmp(n, "localhost") && !strcmp(s, "http"));
	T(!names("127.0.0.1", 514, NULL, 0, s, sizeof s, NI_DGRAM) && !strcmp(s, "syslog"));
	T(!names("::ffff:127.0.0.1", 80, n, sizeof n, NULL, 0, 0) && !strcmp(n, "localhost"));
	T(!names("::", 47999, n, sizeof n, s, sizeof s, 0) && !strcmp(n, "::") && !strcmp(s, "47999"));
	T(names("::", 80, n, sizeof n, NULL, 0, NI_NAMEREQD) == EAI_NONAME);
	T(names("127.0.0.1", 80, n, 4, NULL, 0, 0) == EAI_OVERFLOW && names("127.0.0.1", 80, NULL, 0, s, 2, 0) == EAI_OVERFLOW);
	T(names("127.0.0.1", 80, NULL, 0, NULL, 0, 0) == EAI_NONAME);
	struct sockaddr_in in = { .sin_family = AF_INET };
	T(getnameinfo((struct sockaddr *)&in, 4, n, sizeof n, NULL, 0, 0) == EAI_FAMILY);
	in.sin_family = 99;
	T(getnameinfo((struct sockaddr *)&in, sizeof in, n, sizeof n, NULL, 0, 0) == EAI_FAMILY);
	T(strcmp(gai_strerror(EAI_NONAME), gai_strerror(EAI_SERVICE)) && *gai_strerror(12345));

	struct servent *e = getservbyname("http", "tcp");
	T(e && ntohs(e->s_port) == 80 && !strcmp(e->s_name, "http") && !strcmp(e->s_proto, "tcp"));
	T((e = getservbyname("www", NULL)) && !strcmp(e->s_name, "http") && !getservbyname("http", "nope"));
	T((e = getservbyport(htons(443), "tcp")) && !strcmp(e->s_name, "https") && !getservbyport(htons(47999), NULL));
	int k = 0;
	setservent(1);
	while ((e = getservent())) k++;
	// a lookup starts at the first again, & keeps it open
	T(k > 30 && getservbyname("ssh", "tcp") && getservent());
	endservent();
	struct protoent *p = getprotobyname("tcp");
	T(p && p->p_proto == 6 && !strcmp(p->p_name, "tcp") && p->p_aliases[0] && !strcmp(p->p_aliases[0], "TCP") && !p->p_aliases[1]);
	T((p = getprotobyname("UDP")) && p->p_proto == 17 && (p = getprotobynumber(1)) && !strcmp(p->p_name, "icmp") && !getprotobynumber(255 + 99));
	sethostent(0);
	struct hostent *h = gethostent();
	T(h && h->h_length == (h->h_addrtype == AF_INET ? 4 : 16) && h->h_addr_list[0] && !h->h_addr_list[1]);
	endhostent();

	char i[IF_NAMESIZE];
	T(if_nametoindex("lo") == 1 && !if_nametoindex("nope") && if_indextoname(1, i) && !strcmp(i, "lo") && !if_indextoname(9999, i) && errno == ENXIO);
	struct if_nameindex *v = if_nameindex();
	T(v && v->if_index == 1 && !strcmp(v->if_name, "lo"));
	if_freenameindex(v);

	// a server & a client that only know names
	struct addrinfo f = { .ai_flags = AI_PASSIVE, .ai_family = AF_INET, .ai_socktype = S };
	int l, c;
	T(!getaddrinfo(NULL, "0", &f, &a) && (l = socket(a->ai_family, a->ai_socktype, a->ai_protocol)) >= 0 && !bind(l, a->ai_addr, a->ai_addrlen) && !listen(l, 1));
	freeaddrinfo(a);
	socklen_t len = sizeof in;
	T(!getsockname(l, (struct sockaddr *)&in, &len));
	snprintf(s, sizeof s, "%d", ntohs(in.sin_port));
	f.ai_flags = 0;
	T(!getaddrinfo("localhost", s, &f, &a) && (c = socket(a->ai_family, a->ai_socktype, a->ai_protocol)) >= 0 && !connect(c, a->ai_addr, a->ai_addrlen));
	freeaddrinfo(a);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t

# what's in the files here, which can change
cat >h.c <<'X'
#include <arpa/inet.h>
#include <netdb.h>
#include <stdio.h>
int main(int c, char **v) {
	struct addrinfo h = { .ai_flags = AI_CANONNAME | (c > 2 ? AI_V4MAPPED | AI_ALL : 0), .ai_family = c > 2 ? AF_INET6 : 0, .ai_socktype = SOCK_STREAM }, *a;
	char n[60];
	int e = getaddrinfo(v[1], NULL, &h, &a);
	if (e) return puts(gai_strerror(e)), 1;
	printf("%s:", a->ai_canonname);
	for (struct addrinfo *i = a; i; i = i->ai_next) printf(" %s", getnameinfo(i->ai_addr, i->ai_addrlen, n, sizeof n, NULL, 0, NI_NUMERICHOST) ? "?" : n);
	e = getnameinfo(a->ai_addr, a->ai_addrlen, n, sizeof n, NULL, 0, NI_NAMEREQD);
	printf("\n%s\n", e ? gai_strerror(e) : n);
	struct netent *t = getnetbyname("loopback");
	return !t || t->n_net != 0x7f000000 || !getnetbyaddr(0x7f000000, AF_INET);
}
X
ok 0 '' c17 -o h h.c
printf '10.9.8.7 box.example.org Box  # here\n\n# 1.1.1.1 no\n10.9.8.6 alone\nfe80::9 box\nbad.address no\n' >>/etc/hosts
ok 0 'box.example.org: 10.9.8.7 fe80::9\nbox.example.org\n' ./h box
ok 0 'box.example.org: ::ffff:10.9.8.7 fe80::9\nbox.example.org\n' ./h box x
ok 0 'localhost: 127.0.0.1 ::1\nlocalhost\n' ./h localhost

# DNS, from a server in here
cat >d.c <<'X'
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <unistd.h>
static unsigned char q[600], a[2000];
static int n, tcp;
static void rr(const char *name, int type, const void *p, int len) {
	// c00c is the name that was asked for
	if (name) { memcpy(a + n, name, strlen(name) + 1); n += strlen(name) + 1; }
	else { a[n++] = 0xc0; a[n++] = 12; }
	memcpy(a + n, (unsigned char[10]){ 0, type, 0, 1, 0, 0, 0, 9, len >> 8, len }, 10);
	memcpy(a + n + 10, p, len);
	n += 10 + len;
	a[7]++;
}
// makes the answer to the k bytes in q
static void answer(int k) {
	const char *name = (char *)q + 12;
	int type = q[k - 3];
#define IS(s) !strcasecmp(name, s)
	memset(a, 0, sizeof a);
	memcpy(a, q, n = k);
	a[2] = 0x81;
	if (IS("\3box\4test") || IS("\5short\3sub\4test")) { if (type == 1) rr(NULL, 1, "\12\1\1\1", 4); }
	else if (IS("\3www\4test")) {
		rr(NULL, 5, "\3box\4test", 10);
		if (type == 1) { rr("\5other\4test", 1, "\12\6\6\6", 4); rr("\3BOX\4test", 1, "\12\1\1\1", 4); }
	} else if (IS("\4both\4test")) {
		if (type == 1) rr(NULL, 1, "\12\1\1\2", 4);
		else rr(NULL, 28, "\x20\1\15\270\0\0\0\0\0\0\0\0\0\0\0\1", 16);
	} else if (IS("\3big\4test")) {
		if (type != 1) return;
		if (tcp) for (int i = 1; i < 60; i++) rr(NULL, 1, (unsigned char[4]){ 10, 2, 2, i }, 4);
		else a[2] |= 2;
	} else if (IS("\4loop\4test")) { a[n] = 0xc0; a[n + 1] = n; n += 12; a[7] = 1; }
	else if (IS("\4fail\4test")) a[3] = 2;
	else if (IS("\0011\0011\0011\00210\7in-addr\4arpa")) rr(NULL, 12, "\3ptr\4test", 10);
	else a[3] = 3;
}
int main(void) {
	struct sockaddr_in at = { .sin_family = AF_INET, .sin_port = htons(53), .sin_addr.s_addr = htonl(0x7f000001) }, who;
	socklen_t len = sizeof who;
	int u = socket(AF_INET, SOCK_DGRAM, 0), l = socket(AF_INET, SOCK_STREAM, 0), k;
	if (bind(u, (struct sockaddr *)&at, sizeof at) || bind(l, (struct sockaddr *)&at, sizeof at) || listen(l, 5)) return perror("bind"), 1;
	fclose(fopen("up", "w"));
	alarm(100);
	for (;;) {
		struct pollfd p[2] = { { u, POLLIN }, { l, POLLIN } };
		poll(p, 2, -1);
		if (p[0].revents) {
			tcp = 0;
			k = recvfrom(u, q, sizeof q, 0, (struct sockaddr *)&who, &len);
			answer(k);
			// first one that's not an answer to this
			a[0]++;
			sendto(u, a, n, 0, (struct sockaddr *)&who, len);
			a[0]--;
			sendto(u, a, n, 0, (struct sockaddr *)&who, len);
		}
		if (p[1].revents) {
			int c = accept(l, NULL, NULL);
			tcp = 1;
			k = read(c, q, 2);
			k = read(c, q, sizeof q);
			answer(k);
			// in parts
			write(c, (unsigned char[2]){ n >> 8, n }, 2);
			write(c, a, 100);
			poll(NULL, 0, 5);
			write(c, a + 100, n - 100);
			close(c);
		}
	}
}
X
ok 0 '' c17 -o d d.c
printf 'nameserver 127.0.0.1\nsearch none.test sub.test\noptions timeout:1 attempts:1\n' >/etc/resolv.conf
./d & d=$!
while [ ! -e up ] && kill -0 $d; do sleep 0.02; done
ok 1 'Unknown name\n' ./h no
ok 1 'Unknown name\n' ./h nothing.example.org
ok 1 'Unknown name\n' ./h bad..name
ok 0 'box.test: 10.1.1.1\nptr.test\n' ./h box.test
ok 0 'box.test: ::ffff:10.1.1.1\nptr.test\n' ./h box.test. x
ok 0 'box.test: 10.1.1.1\nptr.test\n' ./h www.test
ok 0 'short.sub.test: 10.1.1.1\nptr.test\n' ./h short
ok 0 '10.1.1.2\n2001:db8::1\nboth.test:\n' sh -c './h both.test | head -n 1 | tr " " "\n" | sort'
ok 0 '60 big.test: 10.2.2.59\n' sh -c './h big.test | awk "NR == 1 { print NF, \$1, \$NF }"'
ok 1 "Unknown name\n" ./h loop.test
ok 1 "The name can't be looked up now\n" ./h fail.test
# nobody answers
kill $d
wait $d 2>/dev/null
ok 1 "The name can't be looked up now\n" ./h box.test
ok 0 'localhost: 127.0.0.1 ::1\nlocalhost\n' ./h LOCALHOST
