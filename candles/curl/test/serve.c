// serve SOCKET [CERT FROM TO]: an http server in the background, on a socket it makes in the current dir. It prints its pid once it can be asked
// With CERT it's https. It makes a certificate for wax.test, good from the year FROM until TO, & writes it to CERT
//   /echo    the request, as it came, with its body
//   /moved   is at /hello
//   /..      the file with that name in the current dir, in chunks. It's sent as gzip if it ends in .gz
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <mbedtls/ctr_drbg.h>
#include <mbedtls/entropy.h>
#include <mbedtls/net_sockets.h>
#include <mbedtls/ssl.h>
#include <psa/crypto.h>

static mbedtls_net_context sock;
static mbedtls_ssl_context tls;
static int secure;

static void die(const char *what) {
	fprintf(stderr, "serve: %s\n", what);
	exit(1);
}
static int get(char *b, size_t n) {
	int r;
	if (!secure) return read(sock.fd, b, n);
	// TLS 1.3 also gives this for a ticket
	do r = mbedtls_ssl_read(&tls, (unsigned char *)b, n); while (r == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET);
	return r;
}
static void put(const char *b, size_t n) {
	while (n) {
		int r = secure ? mbedtls_ssl_write(&tls, (const unsigned char *)b, n) : write(sock.fd, b, n);
		if (r <= 0) exit(1);
		b += r;
		n -= r;
	}
}
static void say(const char *s) { put(s, strlen(s)); }

static void answer(void) {
	static char q[65536], b[5000];
	char path[256], *end, *s;
	size_t n = 0, want = 0;
	int r;
	do {
		if ((r = get(q + n, sizeof q - 1 - n)) <= 0) return;
		q[n += r] = 0;
	} while (!(end = strstr(q, "\r\n\r\n")));
	if ((s = strstr(q, "Content-Length: "))) want = atoi(s + 16);
	want += end + 4 - q;
	if (want >= sizeof q) die("too much");
	while (n < want) {
		if ((r = get(q + n, want - n)) <= 0) return;
		n += r;
	}
	if (sscanf(q, "%*s /%255s", path) != 1) *path = 0;
	if (!strcmp(path, "echo")) {
		snprintf(b, sizeof b, "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: %zu\r\n\r\n", n);
		say(b);
		put(q, n);
		return;
	}
	if (!strcmp(path, "moved")) {
		say("HTTP/1.1 302 Found\r\nConnection: close\r\nLocation: /hello\r\nContent-Length: 0\r\n\r\n");
		return;
	}
	FILE *f = fopen(path, "r");
	if (!f) {
		say("HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 5\r\n\r\nnope\n");
		return;
	}
	say("HTTP/1.1 200 OK\r\nConnection: close\r\nTransfer-Encoding: chunked\r\n");
	s = strrchr(path, '.');
	say(s && !strcmp(s, ".gz") ? "Content-Encoding: gzip\r\n\r\n" : "\r\n");
	while ((n = fread(b, 1, sizeof b, f))) {
		char size[16];
		snprintf(size, sizeof size, "%zx\r\n", n);
		say(size);
		put(b, n);
		say("\r\n");
	}
	say("0\r\n\r\n");
}

static mbedtls_entropy_context bytes;
static mbedtls_ctr_drbg_context rng;
static mbedtls_x509_crt cert;
static mbedtls_pk_context key;

// a new key, & a certificate for it that it signed itself
static void certify(const char *file, const char *from, const char *to) {
	static unsigned char pem[4096];
	char start[32], end[32];
	mbedtls_x509write_cert w;
	mbedtls_x509_san_list name = { .node = { .type = MBEDTLS_X509_SAN_DNS_NAME } };
	name.node.san.unstructured_name.p = (unsigned char *)"wax.test";
	name.node.san.unstructured_name.len = 8;
	snprintf(start, sizeof start, "%s0101000000", from);
	snprintf(end, sizeof end, "%s0101000000", to);
	mbedtls_pk_init(&key);
	mbedtls_x509_crt_init(&cert);
	mbedtls_x509write_crt_init(&w);
	if (mbedtls_pk_setup(&key, mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY))) die("key");
	if (mbedtls_ecp_gen_key(MBEDTLS_ECP_DP_SECP256R1, mbedtls_pk_ec(key), mbedtls_ctr_drbg_random, &rng)) die("key");
	mbedtls_x509write_crt_set_version(&w, MBEDTLS_X509_CRT_VERSION_3);
	mbedtls_x509write_crt_set_md_alg(&w, MBEDTLS_MD_SHA256);
	mbedtls_x509write_crt_set_subject_key(&w, &key);
	mbedtls_x509write_crt_set_issuer_key(&w, &key);
	if (mbedtls_x509write_crt_set_subject_name(&w, "CN=wax.test") || mbedtls_x509write_crt_set_issuer_name(&w, "CN=wax.test")
		|| mbedtls_x509write_crt_set_serial_raw(&w, (unsigned char[]){ 1 }, 1) || mbedtls_x509write_crt_set_validity(&w, start, end)
		|| mbedtls_x509write_crt_set_basic_constraints(&w, 1, 0) || mbedtls_x509write_crt_set_subject_alternative_name(&w, &name)
		|| mbedtls_x509write_crt_pem(&w, pem, sizeof pem, mbedtls_ctr_drbg_random, &rng)
		|| mbedtls_x509_crt_parse(&cert, pem, strlen((char *)pem) + 1)) die("certificate");
	FILE *f = fopen(file, "w");
	if (!f || fputs((char *)pem, f) < 0 || fclose(f)) die(file);
}

int main(int argc, char **argv) {
	static mbedtls_ssl_config conf;
	struct sockaddr_un a = { .sun_family = AF_UNIX };
	if (argc != 2 && argc != 5 || strlen(argv[1]) >= sizeof a.sun_path) die("serve SOCKET [CERT FROM TO]");
	if (argc == 5) {
		secure = 1;
		mbedtls_ssl_config_init(&conf);
		mbedtls_entropy_init(&bytes);
		mbedtls_ctr_drbg_init(&rng);
		if (psa_crypto_init() || mbedtls_ctr_drbg_seed(&rng, mbedtls_entropy_func, &bytes, NULL, 0)) die("no random bytes");
		certify(argv[2], argv[3], argv[4]);
		if (mbedtls_ssl_config_defaults(&conf, MBEDTLS_SSL_IS_SERVER, MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT)) die("config");
		mbedtls_ssl_conf_rng(&conf, mbedtls_ctr_drbg_random, &rng);
		if (mbedtls_ssl_conf_own_cert(&conf, &cert, &key)) die("certificate");
	}
	signal(SIGPIPE, SIG_IGN);
	strcpy(a.sun_path, argv[1]);
	int l = socket(AF_UNIX, SOCK_STREAM, 0);
	if (l < 0 || bind(l, (struct sockaddr *)&a, sizeof a) || listen(l, 5)) die("no socket");
	pid_t pid = fork();
	if (pid < 0) die("fork");
	if (pid) return printf("%d\n", (int)pid) < 0;
	// who asked for the pid waits until all have closed it
	close(1);
	for (;;) {
		if ((sock.fd = accept(l, NULL, NULL)) < 0) die("accept");
		if (secure) {
			mbedtls_ssl_init(&tls);
			if (mbedtls_ssl_setup(&tls, &conf)) die("setup");
			mbedtls_ssl_set_bio(&tls, &sock, mbedtls_net_send, mbedtls_net_recv, NULL);
			// who doesn't trust the certificate ends it here
			if (!mbedtls_ssl_handshake(&tls)) {
				answer();
				mbedtls_ssl_close_notify(&tls);
			}
			mbedtls_ssl_free(&tls);
		} else answer();
		close(sock.fd);
	}
}
