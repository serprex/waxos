// Streams whose file is memory
#include "wax.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

// Where a seek ends up, or -1 with errno set
static long long place(long long at, long long end, long long max, long long off, int wh) {
	long long to = off + (wh == SEEK_CUR ? at : wh == SEEK_END ? end : 0);
	if (wh < SEEK_SET || wh > SEEK_END || to < 0 || to > max) { errno = EINVAL; return -1; }
	return to;
}

typedef struct { char *b; size_t cap, len, at; int app, own; } Fixed;
static int fread1(void *x, char *b, int n) {
	Fixed *f = x;
	size_t left = f->at < f->len ? f->len - f->at : 0;
	if ((size_t)n > left) n = left;
	memcpy(b, f->b + f->at, n);
	f->at += n;
	return n;
}
static int fwrite1(void *x, const char *b, int n) {
	Fixed *f = x;
	if (f->app) f->at = f->len;
	if (n && f->at >= f->cap) { errno = ENOSPC; return -1; }
	if ((size_t)n > f->cap - f->at) n = f->cap - f->at;
	memcpy(f->b + f->at, b, n);
	f->at += n;
	if (f->at > f->len) {
		f->len = f->at;
		if (f->len < f->cap) f->b[f->len] = 0;
	}
	return n;
}
static long long fseek1(void *x, long long off, int wh) {
	Fixed *f = x;
	long long to = place(f->at, f->len, f->cap, off, wh);
	if (to >= 0) f->at = to;
	return to;
}
static void fclose1(void *x) {
	Fixed *f = x;
	if (f->own) free(f->b);
	free(f);
}
FILE *fmemopen(void *restrict b, size_t n, const char *restrict m) {
	static const Io io = { fread1, fwrite1, fseek1, fclose1 };
	int plus = strchr(m, '+') != NULL;
	if (!n || (*m != 'r' && *m != 'w' && *m != 'a')) { errno = EINVAL; return NULL; }
	Fixed *f = calloc(1, sizeof *f);
	if (!f) return NULL;
	f->own = !b;
	f->b = b ? b : calloc(1, n);
	f->cap = n;
	if (!f->b) { free(f); return NULL; }
	if (*m == 'r') f->len = n;
	else if (*m == 'w') *f->b = 0;
	else { f->app = 1; f->at = f->len = strnlen(f->b, n); }
	FILE *s = __stream(&io, f, plus ? 3 : *m == 'r' ? 1 : 2);
	if (!s) fclose1(f);
	return s;
}

// One that grows, of chars or, with wide, of wchar_ts. at & len count those. size tells which is less, as POSIX has it
typedef struct { char *b, **bp; size_t *size, cap, len, at; int wide; mbstate_t st; } Grow;
static void tell(Grow *g) { *g->bp = g->b; *g->size = g->at < g->len ? g->at : g->len; }
static int room(Grow *g, size_t n) {
	size_t w = g->wide ? sizeof(wchar_t) : 1;
	if (n < g->cap) return 0;
	size_t cap = n + n / 2 + 32;
	char *b = cap > 0x7fffffff / w ? NULL : realloc(g->b, cap * w);
	if (!b) { errno = ENOMEM; return -1; }
	// past the end is always 0
	memset(b + g->cap * w, 0, (cap - g->cap) * w);
	g->b = b;
	g->cap = cap;
	return 0;
}
static int gwrite(void *x, const char *b, int n) {
	Grow *g = x;
	// text has at most as many characters as bytes
	if (room(g, g->at + n)) return -1;
	if (g->wide) {
		for (int i = 0; i < n; i++) {
			wchar_t c;
			size_t k = mbrtowc(&c, b + i, 1, &g->st);
			if (k == (size_t)-1) return -1;
			if (k != (size_t)-2) ((wchar_t *)g->b)[g->at++] = c;
		}
	} else {
		memcpy(g->b + g->at, b, n);
		g->at += n;
	}
	if (g->at > g->len) g->len = g->at;
	tell(g);
	return n;
}
static long long gseek(void *x, long long off, int wh) {
	Grow *g = x;
	long long to = place(g->at, g->len, 0x7fffffff, off, wh);
	if (to < 0) return -1;
	if (to != (long long)g->at) g->st = (mbstate_t){0};
	g->at = to;
	tell(g);
	return to;
}
static FILE *grow(char **bp, size_t *size, int wide) {
	static const Io io = { NULL, gwrite, gseek, free };
	Grow *g = calloc(1, sizeof *g);
	if (!g) return NULL;
	g->bp = bp;
	g->size = size;
	g->wide = wide;
	FILE *s = room(g, 0) ? NULL : __stream(&io, g, 2);
	if (!s) { free(g->b); free(g); return NULL; }
	tell(g);
	return s;
}
FILE *open_memstream(char **b, size_t *n) { return grow(b, n, 0); }
FILE *open_wmemstream(wchar_t **b, size_t *n) { return grow((char **)b, n, 1); }
