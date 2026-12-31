// fetch URL [SHA256]    writes the file at an https URL to stdout, once all of it is here & has that SHA-256. Else it writes nothing.
// Certificates aren't checked, as this has no code for that. So someone in between can see what's asked for, but can't change what we get.
// Without a SHA-256 they can change that too.
// Status: 0, 1 when it can't get it or it's another file, 2 when used wrong
#include <errno.h>
#include <netdb.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <unistd.h>
#include "picotls.h"
#include "picotls/minicrypto.h"
#include "sha2.h"

enum { URL = 4096, HOPS = 10 };
static const char *url;

static void die(const char *fmt, ...) {
	va_list a;
	fprintf(stderr, "fetch: %s: ", url);
	va_start(a, fmt);
	vfprintf(stderr, fmt, a);
	va_end(a);
	fputc('\n', stderr);
	exit(1);
}

// ---- TLS

static int sock;
static ptls_t *tls;
static unsigned char in[65536]; // what came, as it was sent, & which of it is still to be decrypted
static size_t from, to;
static ptls_buffer_t got; // what came, decrypted, & how much of it was read
static size_t at;

static void put(ptls_buffer_t *b) {
	for (size_t k = 0; k < b->off;) {
		ssize_t n = write(sock, b->base + k, b->off - k);
		if (n < 0) die("%s", strerror(errno));
		k += n;
	}
	ptls_buffer_dispose(b);
}
// reads more to got. Gives 0 at the end
static int more(int shaking) {
	size_t had = got.off;
	for (;;) {
		if (from == to) {
			ssize_t n = read(sock, in, sizeof in);
			if (n < 0) die("%s", strerror(errno));
			if (!n) return 0;
			from = 0;
			to = n;
		}
		size_t n = to - from;
		int e;
		if (shaking) {
			ptls_buffer_t out;
			ptls_buffer_init(&out, "", 0);
			e = ptls_handshake(tls, &out, in + from, &n, NULL);
			put(&out);
		} else e = ptls_receive(tls, &got, in + from, &n);
		from += n;
		if (e == PTLS_ALERT_TO_PEER_ERROR(PTLS_ALERT_CLOSE_NOTIFY) || e == PTLS_ALERT_CLOSE_NOTIFY + PTLS_ERROR_CLASS_PEER_ALERT) return 0;
		if (e && e != PTLS_ERROR_IN_PROGRESS) die(shaking ? "TLS error %d. It may not have TLS 1.3" : "TLS error %d", e);
		if (shaking ? !e : got.off > had) return 1;
	}
}
static void dial(const char *host, const char *port) {
	static ptls_key_exchange_algorithm_t *keys[] = { &ptls_minicrypto_x25519, NULL };
	// AES is much slower here
	static ptls_cipher_suite_t *suites[] = { &ptls_minicrypto_chacha20poly1305sha256, &ptls_minicrypto_aes128gcmsha256, NULL };
	static ptls_context_t ctx;
	struct addrinfo want = { .ai_socktype = SOCK_STREAM }, *first, *a;
	int e = getaddrinfo(host, port, &want, &first);
	if (e) die("%s: %s", host, gai_strerror(e));
	for (a = first; a; a = a->ai_next) {
		sock = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
		if (sock >= 0 && !connect(sock, a->ai_addr, a->ai_addrlen)) break;
		e = errno;
		if (sock >= 0) close(sock);
	}
	if (!a) die("%s: %s", host, strerror(e));
	freeaddrinfo(first);
	ctx.random_bytes = ptls_minicrypto_random_bytes;
	ctx.get_time = &ptls_get_time;
	ctx.key_exchanges = keys;
	ctx.cipher_suites = suites;
	tls = ptls_new(&ctx, 0);
	if (!tls || ptls_set_server_name(tls, host, 0)) die("no memory");
	ptls_buffer_init(&got, "", 0);
	at = from = to = 0;
	ptls_buffer_t out;
	ptls_buffer_init(&out, "", 0);
	e = ptls_handshake(tls, &out, NULL, NULL, NULL);
	if (e != PTLS_ERROR_IN_PROGRESS) die("TLS error %d", e);
	put(&out);
	if (!more(1)) die("%s ended the connection", host);
}

// ---- HTTP/1.1

// the next line, without its end. It's there until the next call
static char *line(void) {
	for (size_t k = at;; k++) {
		while (k == got.off) if (!more(0)) die("it was cut short");
		if (got.base[k] == '\n') {
			char *s = (char *)got.base + at;
			got.base[k] = 0;
			if (k > at && got.base[k - 1] == '\r') got.base[k - 1] = 0;
			at = k + 1;
			return s;
		}
	}
}
static unsigned char *body;
static size_t len;
// moves n bytes to body, or all there are until the end if n is -1
static void take(size_t n) {
	while (n) {
		if (at == got.off) {
			at = got.off = 0;
			if (!more(0)) {
				if (n == (size_t)-1) return;
				die("it was cut short");
			}
		}
		size_t k = got.off - at;
		if (n != (size_t)-1) {
			if (k > n) k = n;
			n -= k;
		}
		if (!(body = realloc(body, len + k))) die("no memory");
		memcpy(body + len, got.base + at, k);
		len += k;
		at += k;
	}
}
static size_t number(const char *s, int base) {
	char *end;
	errno = 0;
	unsigned long n = strtoul(s, &end, base);
	if (end == s || errno || strchr("+-", *s) || n > (size_t)-1 / 2) die("bad size %s", s);
	return n;
}
static const char *field(const char *s, const char *name) {
	size_t n = strlen(name);
	if (strncasecmp(s, name, n) || s[n] != ':') return NULL;
	return s + n + 1 + strspn(s + n + 1, " \t");
}
// Asks for u. If it's elsewhere, puts where in u & gives 0, else it's in body
static int ask(char *u) {
	char host[256], *port, *s, to[URL] = "";
	size_t n;
	if (strncasecmp(u, "https://", 8)) die("%s isn't https", u);
	for (s = u; *s; s++) if (*s <= ' ' || *s == 127) die("bad URL");
	if ((s = strchr(u, '#'))) *s = 0;
	const char *path = u + 8 + strcspn(u + 8, "/?");
	n = path - (u + 8);
	if (!n || n >= sizeof host || memchr(u + 8, '@', n) || memchr(u + 8, '[', n)) die("bad URL");
	memcpy(host, u + 8, n);
	host[n] = 0;
	port = strchr(host, ':');
	if (port) *port++ = 0;
	dial(host, port ? port : "443");
	ptls_buffer_t out;
	ptls_buffer_init(&out, "", 0);
	static char q[URL + 512];
	int k = snprintf(q, sizeof q, "GET %s%s HTTP/1.1\r\nHost: %.*s\r\nUser-Agent: fetch\r\nConnection: close\r\n\r\n", *path == '/' ? "" : "/", path, (int)n, u + 8);
	if (ptls_send(tls, &out, q, k)) die("no memory");
	put(&out);

	int st, chunked, moved;
	size_t size;
	do {
		s = line();
		if (strncmp(s, "HTTP/1.", 7) || strlen(s) < 12) die("that's not HTTP");
		st = atoi(s + 9);
		chunked = 0;
		size = -1;
		while (*(s = line())) {
			const char *v;
			if ((v = field(s, "Content-Length"))) size = number(v, 10);
			else if ((v = field(s, "Transfer-Encoding"))) chunked = !strcasecmp(v, "chunked");
			else if ((v = field(s, "Location")) && strlen(v) < sizeof to) strcpy(to, v);
		}
	} while (st / 100 == 1);
	moved = st == 301 || st == 302 || st == 303 || st == 307 || st == 308;
	if (!moved && st != 200) die("%s says %d", host, st);
	if (moved) {
		if (*to == '/' && to[1] != '/') {
			if (n + 8 + strlen(to) >= URL) die("bad URL");
			strcpy(u + 8 + n, to);
		} else strcpy(u, to);
	} else if (chunked) {
		while ((size = number(line(), 16))) {
			take(size);
			line();
		}
	} else take(size);
	ptls_free(tls);
	ptls_buffer_dispose(&got);
	close(sock);
	return !moved;
}

int main(int argc, char **argv) {
	static char u[URL];
	unsigned char sum[32];
	char hex[65];
	cf_sha256_context h;
	if (argc < 2 || argc > 3 || strlen(argv[1]) >= URL || (argc == 3 && (strlen(argv[2]) != 64 || strspn(argv[2], "0123456789abcdef") != 64))) {
		fputs("usage: fetch URL [SHA256]\n", stderr);
		return 2;
	}
	url = argv[1];
	signal(SIGPIPE, SIG_IGN);
	strcpy(u, url);
	for (int k = 0; !ask(u); k++) if (k == HOPS) die("it's always elsewhere");
	cf_sha256_init(&h);
	cf_sha256_update(&h, body, len);
	cf_sha256_digest_final(&h, sum);
	for (int k = 0; k < 32; k++) snprintf(hex + 2 * k, 3, "%02x", sum[k]);
	if (argc == 3 && strcmp(hex, argv[2])) die("it's another file, with SHA-256 %s", hex);
	if (fwrite(body, 1, len, stdout) != len || fflush(stdout)) die("can't write it: %s", strerror(errno));
	return 0;
}
