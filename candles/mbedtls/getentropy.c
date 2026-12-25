// Where mbedTLS gets its random bytes
#include <limits.h>
#include <unistd.h>
#include "mbedtls/entropy.h"
#include "entropy_poll.h"

int mbedtls_hardware_poll(void *data, unsigned char *out, size_t n, size_t *got) {
	(void)data;
	if (n > GETENTROPY_MAX) n = GETENTROPY_MAX;
	*got = 0;
	if (getentropy(out, n)) return MBEDTLS_ERR_ENTROPY_SOURCE_FAILED;
	*got = n;
	return 0;
}
