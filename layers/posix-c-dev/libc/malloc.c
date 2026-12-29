// Memory is cut into chunks, each with its size & that of the one before if that's free, so a freed one joins its neighbours.
// What malloc gives goes on over the next chunk's prev, so each only costs 4 bytes.
// Free chunks are in lists by size: one for each size up to 512, then 4 for each doubling
#include "wax.h"
#include <stdlib.h>
#include <string.h>

typedef struct Chunk Chunk;
struct Chunk {
	unsigned prev, size; // in bytes, with these 8. prev is only set when the one before is free. size has the flags too
	Chunk *next, *back;  // only in free ones
};
enum { USED = 1, BEFORE = 2 }; // this one is in use, the one before is
enum { HEAD = 8, COST = 4, MIN = 16, NBIN = 160 };

extern char __heap_base[];
static Chunk *bins[NBIN];
static unsigned int used[5];
static Chunk *end;  // a used chunk with no size, after all others

static Chunk *at(Chunk *c, unsigned n) { return (Chunk *)((char *)c + n); }
static unsigned sizeof1(Chunk *c) { return c->size & ~7u; }
static void resize(Chunk *c, unsigned n) { c->size = n | USED | (c->size & BEFORE); }
static unsigned need(size_t n) { return n < MIN - COST ? MIN : (n + COST + 7) & ~7u; }

static int bin(unsigned n) {
	if (n <= 512) return n / 8;
	int l = 31 - __asm__(int, "i32.clz", n);
	return 64 + (l - 9) * 4 + (n >> (l - 2) & 3);
}

// Those before & after c are in use
static void put(Chunk *c, unsigned n) {
	Chunk *a = at(c, n);
	c->size = n | BEFORE;
	a->prev = n;
	a->size &= ~BEFORE;
	int b = bin(n);
	used[b >> 5] |= (1u << (b & 31));
	Chunk **bin_ptr = &bins[b];
	c->back = NULL;
	c->next = *bin_ptr;
	if (*bin_ptr) (*bin_ptr)->back = c;
	*bin_ptr = c;
}

static void take(Chunk *c) {
	int b = bin(sizeof1(c));
	if (c->back) c->back->next = c->next;
	else bins[b] = c->next;
	if (c->next) c->next->back = c->back;
	if (!bins[b]) used[b >> 5] &= ~(1u << (b & 31));
}

// Uses n bytes of c, which has size bytes & isn't in a list
static void *use(Chunk *c, unsigned size, unsigned n) {
	if (size - n >= MIN) {
		put(at(c, n), size - n);
		size = n;
	} else at(c, size)->size |= BEFORE;
	resize(c, size);
	return (char *)c + HEAD;
}

static int grow(unsigned n) {
	unsigned have = __asm__(unsigned, "memory.size") << 16;
	if (!end) {
		// what's left of the pages the program starts with
		Chunk *c = (Chunk *)__heap_base;
		end = (Chunk *)(have - HEAD);
		unsigned s = (char *)end - (char *)c;
		c->size = s | USED | BEFORE;
		end->size = USED;
		free((char *)c + HEAD);
		if (s >= n) return 1;
	}
	unsigned want = n + 65535, some = have / 2; // growing can move all of it, so not often
	if (some < 262144) some = 262144;
	int pages = (want > some ? want : some) >> 16;
	if (__asm__(int, "memory.grow", pages) < 0) {
		pages = want >> 16;
		if (__asm__(int, "memory.grow", pages) < 0) return 0;
	}
	Chunk *c = end;
	unsigned s = (unsigned)pages << 16;
	end = at(c, s);
	end->size = USED;
	resize(c, s);
	free((char *)c + HEAD);
	return 1;
}

void *malloc(size_t n) {
	void *r = NULL;
	if (n > 0x7ffe0000) { errno = ENOMEM; return NULL; }
	n = need(n);
	LOCK(L_HEAP);
	do {
		int i = bin(n);
		for (; i < NBIN; i = (i + 32) & ~31) {
			unsigned int word = used[i >> 5];
			unsigned int available = word & (~0u << (i & 31));
			if (available) {
				int found = (i & ~31) + __asm__(int, "i32.ctz", available);
				if (found < NBIN) {
					for (Chunk *c = bins[found]; c; c = c->next)
						if (sizeof1(c) >= n) {
							take(c);
							r = use(c, sizeof1(c), n);
							goto end;
						}
				}
			}
		}
	} while (grow(n));
	errno = ENOMEM;
end:
	UNLOCK(L_HEAP);
	return r;
}

void free(void *p) {
	if (!p) return;
	Chunk *c = (Chunk *)((char *)p - HEAD);
	LOCK(L_HEAP);
	unsigned n = sizeof1(c);
	Chunk *a = at(c, n);
	if (!(a->size & USED)) { take(a); n += sizeof1(a); }
	if (!(c->size & BEFORE)) {
		n += c->prev;
		c = (Chunk *)((char *)c - c->prev);
		take(c);
	}
	put(c, n);
	UNLOCK(L_HEAP);
}

void *calloc(size_t a, size_t b) {
	unsigned long long n = (unsigned long long)a * b;
	if (n > 0x7ffe0000) { errno = ENOMEM; return NULL; }
	void *p = malloc(n);
	if (p) memset(p, 0, n);
	return p;
}

void *realloc(void *p, size_t n) {
	if (!p) return malloc(n);
	if (n > 0x7ffe0000) { errno = ENOMEM; return NULL; }
	Chunk *c = (Chunk *)((char *)p - HEAD);
	unsigned have = sizeof1(c), want = need(n);
	if (want > have) {
		LOCK(L_HEAP);
		Chunk *a = at(c, have);
		int fits = !(a->size & USED) && have + sizeof1(a) >= want;
		if (fits) {
			take(a);
			use(c, have + sizeof1(a), want);
		}
		UNLOCK(L_HEAP);
		if (fits) return p;
		void *q = malloc(n);
		if (!q) return NULL;
		memcpy(q, p, have - COST);
		free(p);
		return q;
	}
	if (have - want >= MIN) {
		LOCK(L_HEAP);
		resize(c, want);
		Chunk *r = at(c, want);
		r->size = (have - want) | USED | BEFORE;
		free((char *)r + HEAD);
		UNLOCK(L_HEAP);
	}
	return p;
}

void *reallocarray(void *p, size_t a, size_t b) {
	unsigned long long n = (unsigned long long)a * b;
	if (n > 0x7ffe0000) { errno = ENOMEM; return NULL; }
	return realloc(p, n);
}

void *aligned_alloc(size_t al, size_t n) {
	if (al & (al - 1)) { errno = EINVAL; return NULL; }
	if (al <= 8) return malloc(n);
	if (n > 0x7ffe0000 - al - MIN) { errno = ENOMEM; return NULL; }
	char *p = malloc(n + al + MIN);
	if (!p || !((uintptr_t)p & (al - 1))) return p;
	// the part in front becomes a chunk of its own
	char *q = (char *)(((uintptr_t)p + MIN + al - 1) & ~(al - 1));
	Chunk *c = (Chunk *)(p - HEAD), *d = (Chunk *)(q - HEAD);
	LOCK(L_HEAP);
	unsigned all = sizeof1(c), cut = q - p;
	resize(c, cut);
	d->size = (all - cut) | USED | BEFORE;
	free(p);
	UNLOCK(L_HEAP);
	return q;
}

int posix_memalign(void **r, size_t al, size_t n) {
	if (al < sizeof(void *) || al & (al - 1)) return EINVAL;
	int e = errno;
	void *p = aligned_alloc(al, n);
	errno = e;
	if (!p) return ENOMEM;
	*r = p;
	return 0;
}
