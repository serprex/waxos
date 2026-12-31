// Internet addresses, mostly as text
#include "wax.h"
#include <arpa/inet.h>
#include <endian.h>
#include <net/if.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const struct in6_addr in6addr_any = IN6ADDR_ANY_INIT, in6addr_loopback = IN6ADDR_LOOPBACK_INIT;
int __in6(const uint8_t *p, int n) {
	int k = 0;
	while (n--) k += p[n] != 0;
	return k;
}

uint32_t htonl(uint32_t v) { return __swap32(v); }
uint32_t ntohl(uint32_t v) { return __swap32(v); }
uint16_t htons(uint16_t v) { return __swap16(v); }
uint16_t ntohs(uint16_t v) { return __swap16(v); }

const char *inet_ntop(int af, const void *restrict a, char *restrict out, socklen_t n) {
	const unsigned char *p = a;
	char b[INET6_ADDRSTRLEN], *s = b;
	if (af == AF_INET) snprintf(b, sizeof b, "%d.%d.%d.%d", p[0], p[1], p[2], p[3]);
	else if (af == AF_INET6) {
		unsigned w[8];
		int best = -1, len = 1;
		for (int i = 0; i < 8; i++) w[i] = p[i * 2] << 8 | p[i * 2 + 1];
		// the longest run of 2 zeros or more becomes ::
		for (int i = 0, k; i < 8; i += k + 1) {
			for (k = 0; i + k < 8 && !w[i + k]; k++) ;
			if (k > len) { best = i; len = k; }
		}
		*s = 0;
		int v4 = !best && len == 5 && w[5] == 0xffff;
		for (int i = 0; i < 8; i++) {
			if (i == best) { s = stpcpy(s, "::"); i += len - 1; continue; }
			if (i == 6 && v4) { snprintf(s, b + sizeof b - s, ":%d.%d.%d.%d", p[12], p[13], p[14], p[15]); break; }
			s += snprintf(s, b + sizeof b - s, "%s%x", i && i != best + len ? ":" : "", w[i]);
		}
	} else { errno = EAFNOSUPPORT; return NULL; }
	if (strlcpy(out, b, n) >= n) { errno = ENOSPC; return NULL; }
	return out;
}

// Reads 4 numbers to o. They have no zeros in front, which some would take for octal
static int four(const char *s, unsigned char *o) {
	for (int i = 0; i < 4; i++) {
		int v = 0, k = 0;
		for (; s[k] >= '0' && s[k] <= '9' && k < 3; k++) v = v * 10 + s[k] - '0';
		if (!k || v > 255 || (k > 1 && *s == '0') || s[k] != (i < 3 ? '.' : 0)) return 0;
		o[i] = v;
		s += k + 1;
	}
	return 1;
}
int inet_pton(int af, const char *restrict s, void *restrict out) {
	unsigned char b[16] = {0};
	int n = 0, gap = -1;
	if (af == AF_INET) {
		if (!four(s, b)) return 0;
		memcpy(out, b, 4);
		return 1;
	}
	if (af != AF_INET6) { errno = EAFNOSUPPORT; return -1; }
	if (*s == ':' && *++s != ':') return 0;
	for (;;) {
		if (*s == ':') {
			// the second of ::
			if (gap >= 0) return 0;
			gap = n;
			if (!*++s) break;
			if (*s == ':') return 0;
		}
		if (n > 14) return 0;
		unsigned v = 0;
		int k = 0;
		for (; k < 4; k++) {
			int c = s[k], d = c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : -1;
			if (d < 0) break;
			v = v << 4 | d;
		}
		if (!k) return 0;
		if (s[k] == '.') {
			if (n > 12 || !four(s, b + n)) return 0;
			n += 4;
			break;
		}
		b[n++] = v >> 8;
		b[n++] = v;
		s += k;
		if (!*s) break;
		if (*s++ != ':' || !*s) return 0;
	}
	if (gap < 0 ? n < 16 : n > 14) return 0;
	if (gap >= 0) {
		memmove(b + 16 - (n - gap), b + gap, n - gap);
		memset(b + gap, 0, 16 - n);
	}
	memcpy(out, b, 16);
	return 1;
}

char *inet_ntoa(struct in_addr a) {
	static char b[INET_ADDRSTRLEN];
	return (char *)inet_ntop(AF_INET, &a, b, sizeof b);
}
// The older form: 1 to 4 numbers, as C writes them. The last one is for all the bytes that are left
in_addr_t inet_addr(const char *s) {
	unsigned v = 0;
	for (int left = 32; ; s++) {
		char *e;
		if (*s < '0' || *s > '9') return -1;
		unsigned long long n = strtoull(s, &e, 0);
		s = e;
		if (*s == '.' && left > 8 && n < 256) { left -= 8; v |= (unsigned)n << left; continue; }
		// blanks can follow
		if ((*s && !strchr(" \t\n\v\f\r", *s)) || n >> left) return -1;
		return htonl(v | (unsigned)n);
	}
}

// ---- interfaces: only the one inside

unsigned if_nametoindex(const char *s) {
	if (!strcmp(s, "lo")) return 1;
	errno = ENODEV;
	return 0;
}
char *if_indextoname(unsigned i, char *s) {
	if (i == 1) return strcpy(s, "lo");
	errno = ENXIO;
	return NULL;
}
struct if_nameindex *if_nameindex(void) {
	struct if_nameindex *v = calloc(2, sizeof *v);
	if (v) v[0] = (struct if_nameindex){ 1, "lo" };
	return v;
}
void if_freenameindex(struct if_nameindex *v) { free(v); }
