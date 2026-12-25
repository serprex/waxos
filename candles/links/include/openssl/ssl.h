// The part of OpenSSL that Links calls. ssl.c does it with mbedTLS
#ifndef LINKS_SSL_H
#define LINKS_SSL_H
#include <stddef.h>

// there are no client certificates
#define OPENSSL_NO_STDIO

typedef struct ssl_ctx SSL_CTX;
typedef struct ssl SSL;
typedef struct x509 X509;
typedef struct x509_name X509_NAME;
typedef struct x509_chain X509_CHAIN;
typedef int SSL_METHOD;
#define STACK_OF(type) type##_CHAIN

#define OPENSSL_VERSION 0
const char *OpenSSL_version(int);
#define SSL_OP_ALL 0
#define OPENSSL_init_ssl(options, settings) ((void)0)
const SSL_METHOD *SSLv23_client_method(void);
SSL_CTX *SSL_CTX_new(void *);
void SSL_CTX_free(SSL_CTX *);
#define SSL_CTX_set_options(ctx, options) ((void)(options))
int SSL_CTX_set_default_verify_paths(SSL_CTX *);
#define SSL_CTX_set_default_passwd_cb(ctx, f) ((void)(f))

SSL *SSL_new(SSL_CTX *);
void SSL_free(SSL *);
int SSL_set_fd(SSL *, int);
#define SSL_CTRL_SET_TLSEXT_HOSTNAME
int SSL_set_tlsext_host_name(SSL *, const char *);
// these give 1 or how many bytes, or less than 1, & then SSL_get_error says why
int SSL_connect(SSL *);
int SSL_read(SSL *, void *, int);
int SSL_write(SSL *, const void *, int);
#define SSL_ERROR_NONE 0
#define SSL_ERROR_SSL 1
#define SSL_ERROR_WANT_READ 2
#define SSL_ERROR_WANT_WRITE 3
#define SSL_ERROR_SYSCALL 5
int SSL_get_error(SSL *, int);
const char *SSL_get_version(SSL *);
const char *SSL_get_cipher_name(SSL *);
int SSL_get_cipher_bits(SSL *, int *);

#define X509_V_OK 0
long SSL_get_verify_result(SSL *);
X509 *SSL_get_peer_certificate(SSL *);
void X509_free(X509 *);
// 1 if the certificate is for that name or address
int X509_check_host(X509 *, const char *, size_t, unsigned, char **);
int X509_check_ip(X509 *, const unsigned char *, size_t, unsigned);
X509_CHAIN *SSL_get_peer_cert_chain(SSL *);
int sk_X509_num(X509_CHAIN *);
X509 *sk_X509_value(X509_CHAIN *, int);
X509_NAME *X509_get_issuer_name(X509 *);
char *X509_NAME_oneline(X509_NAME *, char *, int);

unsigned long ERR_get_error(void);
unsigned long ERR_peek_error(void);
void ERR_error_string_n(unsigned long, char *, size_t);
#endif
