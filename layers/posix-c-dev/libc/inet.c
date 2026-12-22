// Internet addresses as text. There are no sockets yet
#include "wax.h"
#include <arpa/inet.h>
#include <endian.h>
#include <stdio.h>
#include <string.h>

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
			if (i == 6 && v4) { sprintf(s, ":%d.%d.%d.%d", p[12], p[13], p[14], p[15]); break; }
			s += sprintf(s, "%s%x", i && i != best + len ? ":" : "", w[i]);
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
