// tls PORT NAME VERSION: answers https on 127.0.0.1:PORT till it's killed, always with next.html. NAME.pem & NAME.key are its certificate & key.
// VERSION is 2 or 3, for TLS 1.2 or 1.3
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#include <mbedtls/ssl.h>
#include <psa/crypto.h>

static int fd;
static int rnd(void *p, unsigned char *b, size_t n) {
	(void)p;
	for (size_t k; n; b += k, n -= k) if (getentropy(b, k = n > 256 ? 256 : n)) return -1;
	return 0;
}
static int put(void *p, const unsigned char *b, size_t n) { (void)p; return write(fd, b, n); }
static int get(void *p, unsigned char *b, size_t n) { (void)p; return read(fd, b, n); }

int main(int argc, char **argv) {
	struct sockaddr_in a = { .sin_family = AF_INET };
	static mbedtls_ssl_config conf;
	static mbedtls_x509_crt cert;
	static mbedtls_pk_context key;
	static char name[99], page[4096] = "HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n";
	if (argc != 4) return 2;
	// Links hangs up on a bad certificate
	signal(SIGPIPE, SIG_IGN);
	a.sin_port = htons(atoi(argv[1]));
	a.sin_addr.s_addr = inet_addr("127.0.0.1");
	FILE *f = fopen("next.html", "r");
	if (!f || !fread(page + strlen(page), 1, 2000, f)) return perror("next.html"), 1;
	mbedtls_ssl_config_init(&conf);
	mbedtls_x509_crt_init(&cert);
	mbedtls_pk_init(&key);
	psa_crypto_init();
	mbedtls_ssl_config_defaults(&conf, MBEDTLS_SSL_IS_SERVER, MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT);
	mbedtls_ssl_conf_rng(&conf, rnd, NULL);
	int v = *argv[3] == '2' ? MBEDTLS_SSL_VERSION_TLS1_2 : MBEDTLS_SSL_VERSION_TLS1_3;
	mbedtls_ssl_conf_min_tls_version(&conf, v);
	mbedtls_ssl_conf_max_tls_version(&conf, v);
	snprintf(name, sizeof name, "%s.pem", argv[2]);
	int e = mbedtls_x509_crt_parse_file(&cert, name);
	snprintf(name, sizeof name, "%s.key", argv[2]);
	if (e || (e = mbedtls_pk_parse_keyfile(&key, name, NULL, rnd, NULL)) || (e = mbedtls_ssl_conf_own_cert(&conf, &cert, &key))) return printf("%s: -0x%x\n", name, -e), 1;
	int s = socket(AF_INET, SOCK_STREAM, 0);
	if (s < 0 || bind(s, (struct sockaddr *)&a, sizeof a) || listen(s, 4)) return perror("tls"), 1;
	while ((fd = accept(s, 0, 0)) >= 0) {
		mbedtls_ssl_context c;
		unsigned char in[4096];
		mbedtls_ssl_init(&c);
		if (!mbedtls_ssl_setup(&c, &conf)) {
			mbedtls_ssl_set_bio(&c, NULL, put, get, NULL);
			if (!mbedtls_ssl_handshake(&c) && mbedtls_ssl_read(&c, in, sizeof in) > 0) mbedtls_ssl_write(&c, (unsigned char *)page, strlen(page));
			mbedtls_ssl_close_notify(&c);
		}
		mbedtls_ssl_free(&c);
		close(fd);
	}
	return 1;
}
