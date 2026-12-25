// What openssl/ssl.h has, on mbedTLS. Its types are made up: an X509 is an mbedtls_x509_crt, & a chain is the first of its list.
// A bad certificate doesn't end the handshake, as Links asks for what was wrong with it before it sends anything
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <openssl/ssl.h>
#include <mbedtls/error.h>
#include <mbedtls/oid.h>
#include <mbedtls/ssl.h>
#include <mbedtls/version.h>
#include <mbedtls/x509_crt.h>
#include <psa/crypto.h>

struct ssl_ctx { mbedtls_ssl_config conf; mbedtls_x509_crt roots; };
struct ssl { mbedtls_ssl_context s; SSL_CTX *ctx; int fd, err; };
static unsigned long last;	// the last error, less its sign

static int fill_random(void *p, unsigned char *out, size_t n) {
	(void)p;
	for (size_t k; n; out += k, n -= k) {
		k = n > 256 ? 256 : n;
		if (getentropy(out, k)) return MBEDTLS_ERR_SSL_INTERNAL_ERROR;
	}
	return 0;
}

const char *OpenSSL_version(int what) { (void)what; return MBEDTLS_VERSION_STRING_FULL; }
const SSL_METHOD *SSLv23_client_method(void) { static const SSL_METHOD m; return &m; }
SSL_CTX *SSL_CTX_new(void *method) {
	SSL_CTX *c = calloc(1, sizeof *c);
	(void)method;
	if (!c) return NULL;
	mbedtls_ssl_config_init(&c->conf);
	mbedtls_x509_crt_init(&c->roots);
	if (psa_crypto_init() || mbedtls_ssl_config_defaults(&c->conf, MBEDTLS_SSL_IS_CLIENT, MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT)) {
		SSL_CTX_free(c);
		return NULL;
	}
	mbedtls_ssl_conf_rng(&c->conf, fill_random, NULL);
	mbedtls_ssl_conf_authmode(&c->conf, MBEDTLS_SSL_VERIFY_OPTIONAL);
	mbedtls_ssl_conf_ca_chain(&c->conf, &c->roots, NULL);
	return c;
}
void SSL_CTX_free(SSL_CTX *c) {
	mbedtls_ssl_config_free(&c->conf);
	mbedtls_x509_crt_free(&c->roots);
	free(c);
}
// without them no certificate is good
int SSL_CTX_set_default_verify_paths(SSL_CTX *c) { return !mbedtls_x509_crt_parse_file(&c->roots, "/etc/ssl/cert.pem"); }

static int fd_write(void *p, const unsigned char *b, size_t n) {
	ssize_t k = write(((SSL *)p)->fd, b, n);
	return k >= 0 ? k : errno == EAGAIN || errno == EINTR ? MBEDTLS_ERR_SSL_WANT_WRITE : MBEDTLS_ERR_SSL_INTERNAL_ERROR;
}
static int fd_read(void *p, unsigned char *b, size_t n) {
	ssize_t k = read(((SSL *)p)->fd, b, n);
	return k >= 0 ? k : errno == EAGAIN || errno == EINTR ? MBEDTLS_ERR_SSL_WANT_READ : MBEDTLS_ERR_SSL_INTERNAL_ERROR;
}
SSL *SSL_new(SSL_CTX *c) {
	SSL *s = calloc(1, sizeof *s);
	if (!s) return NULL;
	s->ctx = c;
	s->fd = -1;
	mbedtls_ssl_init(&s->s);
	// no name, till there's one
	if (mbedtls_ssl_setup(&s->s, &c->conf) || mbedtls_ssl_set_hostname(&s->s, NULL)) {
		SSL_free(s);
		return NULL;
	}
	mbedtls_ssl_set_bio(&s->s, s, fd_write, fd_read, NULL);
	return s;
}
void SSL_free(SSL *s) {
	mbedtls_ssl_free(&s->s);
	free(s);
}
int SSL_set_fd(SSL *s, int fd) { s->fd = fd; return 1; }
int SSL_set_tlsext_host_name(SSL *s, const char *name) { return !mbedtls_ssl_set_hostname(&s->s, name); }

// notes how r, from mbedTLS, went & gives it as OpenSSL does
static int result(SSL *s, int r) {
	s->err = r == MBEDTLS_ERR_SSL_WANT_READ ? SSL_ERROR_WANT_READ : r == MBEDTLS_ERR_SSL_WANT_WRITE ? SSL_ERROR_WANT_WRITE : r < 0 ? SSL_ERROR_SSL : SSL_ERROR_NONE;
	if (r == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY || r == MBEDTLS_ERR_SSL_CONN_EOF) return 0;
	if (s->err == SSL_ERROR_SSL) last = -r;
	return r < 0 ? -1 : r;
}
int SSL_connect(SSL *s) {
	int r = result(s, mbedtls_ssl_handshake(&s->s));
	return s->err == SSL_ERROR_NONE ? 1 : r;
}
int SSL_read(SSL *s, void *b, int n) {
	int r;
	// TLS 1.3 sends tickets between the data, for a next time that isn't taken up
	do r = mbedtls_ssl_read(&s->s, b, n);
	while (r == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET);
	return result(s, r);
}
int SSL_write(SSL *s, const void *b, int n) { return result(s, mbedtls_ssl_write(&s->s, b, n)); }
int SSL_get_error(SSL *s, int r) { return r > 0 ? SSL_ERROR_NONE : s->err; }
const char *SSL_get_version(SSL *s) { return mbedtls_ssl_get_version(&s->s); }
const char *SSL_get_cipher_name(SSL *s) { return mbedtls_ssl_get_ciphersuite(&s->s); }
int SSL_get_cipher_bits(SSL *s, int *all) {
	const mbedtls_ssl_ciphersuite_t *c = mbedtls_ssl_ciphersuite_from_id(mbedtls_ssl_get_ciphersuite_id_from_ssl(&s->s));
	int n = c ? mbedtls_ssl_ciphersuite_get_cipher_key_bitlen(c) : 0;
	if (all) *all = n;
	return n;
}

// The name is left to X509_check_host, as Links knows it better
long SSL_get_verify_result(SSL *s) { return mbedtls_ssl_get_verify_result(&s->s) & ~(uint32_t)MBEDTLS_X509_BADCERT_CN_MISMATCH; }
X509 *SSL_get_peer_certificate(SSL *s) { return (X509 *)mbedtls_ssl_get_peer_cert(&s->s); }
void X509_free(X509 *x) { (void)x; }
int X509_check_host(X509 *x, const char *name, size_t n, unsigned how, char **got) {
	uint32_t bad = 0;
	char host[256];
	(void)how;
	(void)got;
	if (!n || n >= sizeof host || memchr(name, 0, n)) return 0;
	memcpy(host, name, n);
	host[n] = 0;
	if (host[n - 1] == '.') host[n - 1] = 0;
	// with no roots it says the certificate can't be trusted too, which was looked at before
	int r = mbedtls_x509_crt_verify((mbedtls_x509_crt *)x, NULL, NULL, host, &bad, NULL, NULL);
	return (!r || r == MBEDTLS_ERR_X509_CERT_VERIFY_FAILED) && !(bad & MBEDTLS_X509_BADCERT_CN_MISMATCH);
}
int X509_check_ip(X509 *x, const unsigned char *ip, size_t n, unsigned how) {
	char s[INET6_ADDRSTRLEN];
	return inet_ntop(n == 4 ? AF_INET : AF_INET6, ip, s, sizeof s) && X509_check_host(x, s, strlen(s), how, NULL);
}
X509_CHAIN *SSL_get_peer_cert_chain(SSL *s) { return (X509_CHAIN *)mbedtls_ssl_get_peer_cert(&s->s); }
int sk_X509_num(X509_CHAIN *c) {
	int n = 0;
	for (mbedtls_x509_crt *x = (mbedtls_x509_crt *)c; x; x = x->next) n++;
	return n;
}
X509 *sk_X509_value(X509_CHAIN *c, int i) {
	mbedtls_x509_crt *x = (mbedtls_x509_crt *)c;
	while (i-- > 0) x = x->next;
	return (X509 *)x;
}
X509_NAME *X509_get_issuer_name(X509 *x) { return (X509_NAME *)&((mbedtls_x509_crt *)x)->issuer; }
// as /C=US/O=Name
char *X509_NAME_oneline(X509_NAME *name, char *out, int size) {
	int at = 0;
	*out = 0;
	for (mbedtls_x509_name *n = (mbedtls_x509_name *)name; n; n = n->next) {
		const char *key;
		if (mbedtls_oid_get_attr_short_name(&n->oid, &key)) continue;
		int k = snprintf(out + at, size - at, "/%s=%.*s", key, (int)n->val.len, (char *)n->val.p);
		if (k < 0 || k >= size - at) { out[at] = 0; break; }
		at += k;
	}
	return out;
}

unsigned long ERR_peek_error(void) { return last; }
unsigned long ERR_get_error(void) { unsigned long e = last; last = 0; return e; }
void ERR_error_string_n(unsigned long e, char *out, size_t n) { mbedtls_strerror(-(int)e, out, n); }
