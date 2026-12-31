#include "wax.h"
#include <string.h>
#include <strings.h>
#include <stdlib.h>
#include <ctype.h>
#include <signal.h>
#include <stdio.h>

void *memcpy(void *restrict a, const void *restrict b, size_t n) { __asm__(void, "memory.copy", a, b, n); return a; }
void *memmove(void *a, const void *b, size_t n) { __asm__(void, "memory.copy", a, b, n); return a; }
void *memset(void *a, int c, size_t n) { __asm__(void, "memory.fill", a, c, n); return a; }

void *memchr(const void *s, int c, size_t n) {
	const unsigned char *p = s;
	for (; n; n--, p++)
		if (*p == (unsigned char)c) return (void *)p;
	return NULL;
}
int memcmp(const void *a, const void *b, size_t n) {
	const unsigned char *p = a, *q = b;
	while (n >= 8 && *(const long long *)p == *(const long long *)q) { p += 8; q += 8; n -= 8; }
	for (; n; n--, p++, q++)
		if (*p != *q) return *p - *q;
	return 0;
}
void *memccpy(void *restrict a, const void *restrict b, int c, size_t n) {
	unsigned char *p = a;
	const unsigned char *q = b;
	for (; n; n--)
		if ((*p++ = *q++) == (unsigned char)c) return p;
	return NULL;
}
void *memmem(const void *h, size_t n, const void *s, size_t m) {
	const char *p = h;
	if (!m) return (void *)h;
	for (; n >= m; p++, n--)
		if (*p == *(const char *)s && !memcmp(p, s, m)) return (void *)p;
	return NULL;
}
size_t strlen(const char *s) {
	const char *p = s;
	for (; (uintptr_t)p & 3; p++)
		if (!*p) return p - s;
	// 4 bytes at a time: this is 0 when none of them is
	for (; !((*(const unsigned *)p - 0x01010101) & ~*(const unsigned *)p & 0x80808080); p += 4) ;
	while (*p) p++;
	return p - s;
}
size_t strnlen(const char *s, size_t n) {
	const char *p = memchr(s, 0, n);
	return p ? p - s : n;
}
char *stpcpy(char *restrict a, const char *restrict b) {
	size_t n = strlen(b);
	memcpy(a, b, n + 1);
	return a + n;
}
char *strcpy(char *restrict a, const char *restrict b) { stpcpy(a, b); return a; }
char *stpncpy(char *restrict a, const char *restrict b, size_t n) {
	size_t m = strnlen(b, n);
	memcpy(a, b, m);
	memset(a + m, 0, n - m);
	return a + m;
}
char *strncpy(char *restrict a, const char *restrict b, size_t n) { stpncpy(a, b, n); return a; }
char *strcat(char *restrict a, const char *restrict b) { stpcpy(a + strlen(a), b); return a; }
char *strncat(char *restrict a, const char *restrict b, size_t n) {
	size_t m = strnlen(b, n);
	char *e = a + strlen(a);
	memcpy(e, b, m);
	e[m] = 0;
	return a;
}
size_t strlcpy(char *restrict a, const char *restrict b, size_t n) {
	size_t m = strlen(b);
	if (n) {
		size_t k = m < n ? m : n - 1;
		memcpy(a, b, k);
		a[k] = 0;
	}
	return m;
}
size_t strlcat(char *restrict a, const char *restrict b, size_t n) {
	size_t m = strnlen(a, n);
	return m == n ? n + strlen(b) : m + strlcpy(a + m, b, n - m);
}
char *strchr(const char *s, int c) {
	for (;; s++) {
		if (*s == (char)c) return (char *)s;
		if (!*s) return NULL;
	}
}
char *strrchr(const char *s, int c) {
	const char *r = NULL;
	for (;; s++) {
		if (*s == (char)c) r = s;
		if (!*s) return (char *)r;
	}
}
int strcmp(const char *a, const char *b) {
	for (; *a && *a == *b; a++, b++) ;
	return (unsigned char)*a - (unsigned char)*b;
}
int strncmp(const char *a, const char *b, size_t n) {
	for (; n && *a && *a == *b; a++, b++, n--) ;
	return n ? (unsigned char)*a - (unsigned char)*b : 0;
}
int strcoll(const char *a, const char *b) { return strcmp(a, b); }
size_t strxfrm(char *restrict a, const char *restrict b, size_t n) { return strlcpy(a, b, n); }
int strcasecmp(const char *a, const char *b) {
	for (; *a && tolower((unsigned char)*a) == tolower((unsigned char)*b); a++, b++) ;
	return tolower((unsigned char)*a) - tolower((unsigned char)*b);
}
int strncasecmp(const char *a, const char *b, size_t n) {
	for (; n && *a && tolower((unsigned char)*a) == tolower((unsigned char)*b); a++, b++, n--) ;
	return n ? tolower((unsigned char)*a) - tolower((unsigned char)*b) : 0;
}
static size_t span(const char *s, const char *set, int in) {
	unsigned m[8] = {0};
	const char *p = s;
	for (; *set; set++) m[(unsigned char)*set >> 5] |= 1u << (*set & 31);
	for (; *p && (m[(unsigned char)*p >> 5] >> (*p & 31) & 1) == (unsigned)in; p++) ;
	return p - s;
}
size_t strspn(const char *s, const char *set) { return span(s, set, 1); }
size_t strcspn(const char *s, const char *set) { return span(s, set, 0); }
char *strpbrk(const char *s, const char *set) {
	s += strcspn(s, set);
	return *s ? (char *)s : NULL;
}
char *strstr(const char *h, const char *s) {
	size_t n = strlen(s);
	if (!n) return (char *)h;
	for (; (h = strchr(h, *s)); h++)
		if (!strncmp(h, s, n)) return (char *)h;
	return NULL;
}
char *strtok_r(char *restrict s, const char *restrict set, char **restrict save) {
	if (!s) s = *save;
	s += strspn(s, set);
	if (!*s) { *save = s; return NULL; }
	char *e = s + strcspn(s, set);
	*save = *e ? e + 1 : e;
	*e = 0;
	return s;
}
char *strtok(char *restrict s, const char *restrict set) {
	static char *save;
	return s || save ? strtok_r(s, set, &save) : NULL;
}
char *strndup(const char *s, size_t n) {
	n = strnlen(s, n);
	char *p = malloc(n + 1);
	if (!p) return NULL;
	memcpy(p, s, n);
	p[n] = 0;
	return p;
}
char *strdup(const char *s) { return strndup(s, (size_t)-1 >> 1); }

int ffs(int v) { return v ? __asm__(int, "i32.ctz", v) + 1 : 0; }
int ffsl(long v) { return ffs(v); }
int ffsll(long long v) { return v ? __asm__(int, "i64.ctz i32.wrap_i64", v) + 1 : 0; }

// By WASI's numbers, see errno.h
static const char *const errors[] = {
	"Success", "Argument list too long", "Permission denied", "Address in use", "Address not available", "Address family not supported",
	"Resource temporarily unavailable", "Operation already in progress", "Bad file descriptor", "Bad message", "Device or resource busy",
	"Operation canceled", "No child processes", "Connection aborted", "Connection refused", "Connection reset", "Deadlock avoided",
	"Destination address required", "Argument out of domain", "Disk quota exceeded", "File exists", "Bad address", "File too large",
	"Host unreachable", "Identifier removed", "Illegal byte sequence", "Operation in progress", "Interrupted function call",
	"Invalid argument", "Input/output error", "Socket is connected", "Is a directory", "Too many symbolic links", "Too many open files",
	"Too many links", "Message too long", "Multihop attempted", "Filename too long", "Network is down", "Connection aborted by network",
	"Network unreachable", "Too many files open in system", "No buffer space available", "No such device", "No such file or directory",
	"Exec format error", "No locks available", "Link severed", "Not enough space", "No message of the desired type",
	"Protocol not available", "No space left on device", "Function not implemented", "Socket not connected", "Not a directory",
	"Directory not empty", "State not recoverable", "Not a socket", "Not supported", "Inappropriate ioctl for device",
	"No such device or address", "Value too large", "Owner died", "Operation not permitted", "Broken pipe", "Protocol error",
	"Protocol not supported", "Wrong protocol type for socket", "Result too large", "Read-only file system", "Invalid seek",
	"No such process", "Stale file handle", "Timed out", "Text file busy", "Improper link"
};
char *strerror(int e) {
	static _Thread_local char b[32];
	if (e >= 0 && e < (int)(sizeof errors / sizeof *errors)) return (char *)errors[e];
	snprintf(b, sizeof b, "Unknown error %d", e);
	return b;
}
int strerror_r(int e, char *b, size_t n) { return strlcpy(b, strerror(e), n) >= n ? ERANGE : 0; }
char *strsignal(int s) {
	static const char *const names[] = {
		"Unknown signal", "Hangup", "Interrupt", "Quit", "Illegal instruction", "Trace trap", "Aborted", "Bus error", "Arithmetic exception",
		"Killed", "User signal 1", "Segmentation fault", "User signal 2", "Broken pipe", "Alarm clock", "Terminated", "Unknown signal",
		"Child ended", "Continued", "Stopped", "Stopped from terminal", "Stopped on terminal input", "Stopped on terminal output", "Urgent data", "CPU time limit exceeded", "File size limit exceeded", "", "", "Window changed"
	};
	if (s >= SIGRTMIN && s <= SIGRTMAX) return "Realtime signal";
	return (char *)names[s > 0 && s < 29 && *names[s] ? s : 0];
}
