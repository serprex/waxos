// tls: makes certificates, each NAME.pem & its NAME.key: ca is a root, & signs all but self
//   good, self   for localhost & 127.0.0.1          example   for example.com
//   old          the same, but it ended in 2021     other     for another name & address
// tls PORT NAME VERSION: answers https on 127.0.0.1:PORT till it's killed, always with next.html. NAME.pem & NAME.key are its certificate & key.
// VERSION is 2 or 3, for TLS 1.2 or 1.3
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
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


static void die(const char *what) {
	fprintf(stderr, "tls: %s\n", what);
	exit(1);
}
static void write_to(const char *name, const char *end, const unsigned char *text) {
	char p[99];
	snprintf(p, sizeof p, "%s.%s", name, end);
	FILE *f = fopen(p, "w");
	if (!f || fputs((const char *)text, f) < 0 || fclose(f)) die(p);
}
// Makes NAME.pem & NAME.key, with a new key: good from the year from until to, for host, or for no host when it's a root. by signs it, or it does itself
static void certify(const char *name, const char *host, unsigned char ip, const char *from, const char *to, mbedtls_pk_context *key, mbedtls_pk_context *by) {
	static unsigned char pem[4096], serial;
	unsigned char addr[4] = { 127, 0, 0, ip };
	char start[32], end[32], subject[64];
	mbedtls_x509write_cert w;
	mbedtls_x509_san_list num = { .node = { .type = MBEDTLS_X509_SAN_IP_ADDRESS } }, names = { .node = { .type = MBEDTLS_X509_SAN_DNS_NAME }, .next = &num };
	num.node.san.unstructured_name.p = addr;
	num.node.san.unstructured_name.len = 4;
	names.node.san.unstructured_name.p = (unsigned char *)host;
	names.node.san.unstructured_name.len = host ? strlen(host) : 0;
	snprintf(start, sizeof start, "%s0101000000", from);
	snprintf(end, sizeof end, "%s0101000000", to);
	snprintf(subject, sizeof subject, "C=XX,O=Birds,CN=%s", name);
	serial++;
	mbedtls_pk_init(key);
	mbedtls_x509write_crt_init(&w);
	if (mbedtls_pk_setup(key, mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY)) || mbedtls_ecp_gen_key(MBEDTLS_ECP_DP_SECP256R1, mbedtls_pk_ec(*key), rnd, NULL)) die("key");
	mbedtls_x509write_crt_set_version(&w, MBEDTLS_X509_CRT_VERSION_3);
	mbedtls_x509write_crt_set_md_alg(&w, MBEDTLS_MD_SHA256);
	mbedtls_x509write_crt_set_subject_key(&w, key);
	mbedtls_x509write_crt_set_issuer_key(&w, by ? by : key);
	if (mbedtls_x509write_crt_set_subject_name(&w, subject) || mbedtls_x509write_crt_set_issuer_name(&w, by ? "C=XX,O=Birds,CN=ca" : subject)
		|| mbedtls_x509write_crt_set_serial_raw(&w, &serial, 1) || mbedtls_x509write_crt_set_validity(&w, start, end)
		|| mbedtls_x509write_crt_set_basic_constraints(&w, !host, -1) || host && mbedtls_x509write_crt_set_subject_alternative_name(&w, &names)
		|| mbedtls_x509write_crt_pem(&w, pem, sizeof pem, rnd, NULL)) die("certificate");
	write_to(name, "pem", pem);
	if (mbedtls_pk_write_key_pem(key, pem, sizeof pem)) die("key");
	write_to(name, "key", pem);
	mbedtls_x509write_crt_free(&w);
}
static void certs(void) {
	char from[5], to[5];
	time_t now = time(NULL);
	int year = gmtime(&now)->tm_year + 1900;
	mbedtls_pk_context ca, key;
	snprintf(from, sizeof from, "%d", year - 1);
	snprintf(to, sizeof to, "%d", year + 2);
	certify("ca", NULL, 0, from, to, &ca, NULL);
	certify("good", "localhost", 1, from, to, &key, &ca);
	certify("other", "example.org", 2, from, to, &key, &ca);
	certify("old", "localhost", 1, "2020", "2021", &key, &ca);
	certify("self", "localhost", 1, from, to, &key, NULL);
	certify("example", "example.com", 2, from, to, &key, &ca);
}

int main(int argc, char **argv) {
	struct sockaddr_in a = { .sin_family = AF_INET };
	static mbedtls_ssl_config conf;
	static mbedtls_x509_crt cert;
	static mbedtls_pk_context key;
	static char name[99], page[4096] = "HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n";
	psa_crypto_init();
	if (argc == 1) return certs(), 0;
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
