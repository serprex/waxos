// <ndbm.h>: keys & contents in FILE.pag, in pages of 4 KiB. A key's hash says which page: when one is full it's
// split in two by the next bit of its keys' hashes, & a bit in FILE.dir says it was. The bits make a tree,
// where the kids of bit n are 2n + 1 & 2n + 2.
// A page has how many shorts are used, then for each pair where its key & its content start. Those are put in from
// the page's end
#include "../../posix-c-dev/libc/wax.h"
#include <ndbm.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

enum { PAGE = 4096, SPLITS = 20 };
typedef unsigned short S;
typedef struct { S s[PAGE / 2]; } Page;
struct __dbm {
	int dir, pag, ro, err;
	long bits;                 // how many the .dir has
	long at;                   // the page we have, or -1
	Page p;
	long dirat;                // & the part of .dir
	unsigned char d[PAGE];
	long next;                 // where dbm_nextkey is: a page & a pair in it
	int pair;
	char key[PAGE];            // what dbm_fetch gives, as the page may change
};

static unsigned hash(const char *s, size_t n) {
	unsigned h = 2166136261u;
	while (n--) h = (h ^ (unsigned char)*s++) * 16777619;
	return h ^ h >> 15;
}
static int fail(DBM *b) { b->err = 1; return -1; }

// reads what's there, & 0 for the rest
static int load1(int fd, void *p, long at) {
	ssize_t n = pread(fd, p, PAGE, (off_t)at * PAGE);
	if (n < 0) return -1;
	memset((char *)p + n, 0, PAGE - n);
	return 0;
}
static int load(int fd, void *p, long at) { WHOLE(int, load1(fd, p, at)); }
static int save(int fd, const void *p, long at) { WHOLE(int, pwrite(fd, p, PAGE, (off_t)at * PAGE) == PAGE ? 0 : -1); }

static char *bytes(Page *p) { return (char *)p->s; }
static int sound(Page *p) {
	int n = p->s[0], end = PAGE;
	if (n % 2 || n > PAGE / 2 - 1) return 0;
	for (int i = 1; i <= n; i++) {
		if (p->s[i] > end || p->s[i] < (n + 1) * 2) return 0;
		end = p->s[i];
	}
	return 1;
}
static int page(DBM *b, long at) {
	if (b->at == at) return 0;
	b->at = -1;
	if (load(b->pag, &b->p, at) || !sound(&b->p)) return fail(b);
	b->at = at;
	return 0;
}
static int dirpart(DBM *b, long bit) {
	long at = bit / 8 / PAGE;
	if (b->dirat == at) return 0;
	b->dirat = -1;
	if (load(b->dir, b->d, at)) return fail(b);
	b->dirat = at;
	return 0;
}

static int end(Page *p, int i) { return i > 1 ? p->s[i - 1] : PAGE; }
// Where key k is in p, or 0
static int find(Page *p, datum k) {
	for (int i = 1; i < p->s[0]; i += 2)
		if (end(p, i) - p->s[i] == (int)k.dsize && !memcmp(bytes(p) + p->s[i], k.dptr, k.dsize)) return i;
	return 0;
}
static int fits(Page *p, size_t need) {
	int n = p->s[0];
	return end(p, n + 1) - (n + 3) * 2 >= (int)need;
}
static void put(Page *p, datum k, datum v) {
	int n = p->s[0], at = end(p, n + 1);
	at -= k.dsize;
	if (k.dsize) memcpy(bytes(p) + at, k.dptr, k.dsize);
	p->s[n + 1] = at;
	at -= v.dsize;
	if (v.dsize) memcpy(bytes(p) + at, v.dptr, v.dsize);
	p->s[n + 2] = at;
	p->s[0] = n + 2;
}
static void cut(Page *p, int i) {
	int n = p->s[0], from = p->s[n], size = end(p, i) - p->s[i + 1];
	memmove(bytes(p) + from + size, bytes(p) + from, p->s[i + 1] - from);
	for (; i + 2 <= n; i++) p->s[i] = p->s[i + 2] + size;
	p->s[0] = n - 2;
}
static datum pick(Page *p, int i) { return (datum){ bytes(p) + p->s[i], end(p, i) - p->s[i] }; }

// The page for hash h, with the tree's bit & the hash bits that led there
static int seek(DBM *b, unsigned h, long *bit, unsigned *mask) {
	long n = 0;
	int k = 0;
	while (n < b->bits) {
		if (dirpart(b, n)) return -1;
		if (!(b->d[n / 8 % PAGE] >> n % 8 & 1)) break;
		n = 2 * n + 1 + (h >> k++ & 1);
	}
	*bit = n;
	*mask = (1u << k) - 1;
	return page(b, h & *mask);
}
// Splits pages until there's room in the one for h
static int room(DBM *b, unsigned h, size_t need, long bit, unsigned mask) {
	for (int i = 0; i < SPLITS && !fits(&b->p, need); i++) {
		if (mask >= 1u << 24) break;
		unsigned next = mask + 1;
		static Page half[2];
		half[0].s[0] = half[1].s[0] = 0;
		for (int j = 1; j < b->p.s[0]; j += 2) {
			datum k = pick(&b->p, j);
			put(&half[(hash(k.dptr, k.dsize) & next) != 0], k, pick(&b->p, j + 1));
		}
		long at[2] = { h & mask, (h & mask) | next };
		int me = (h & next) != 0;
		b->at = -1;
		// the new page first, so nothing is lost if the next write fails
		if (save(b->pag, &half[1], at[1]) || dirpart(b, bit)) return fail(b);
		b->d[bit / 8 % PAGE] |= 1 << bit % 8;
		if (save(b->dir, b->d, b->dirat)) { b->dirat = -1; return fail(b); }
		if ((b->dirat + 1) * PAGE * 8 > b->bits) b->bits = (b->dirat + 1) * PAGE * 8;
		if (save(b->pag, &half[0], at[0])) return fail(b);
		b->p = half[me];
		b->at = at[me];
		bit = 2 * bit + 1 + me;
		mask |= next;
	}
	return fits(&b->p, need) ? 0 : fail(b);
}

static DBM *dbm_open1(const char *file, int fl, mode_t mode) {
	size_t n = strlen(file);
	char *name = malloc(n + 5);
	DBM *b = calloc(1, sizeof *b);
	struct stat st;
	if (!name || !b) goto bad;
	if ((fl & O_ACCMODE) == O_WRONLY) fl = (fl & ~O_ACCMODE) | O_RDWR;
	b->ro = (fl & O_ACCMODE) == O_RDONLY;
	b->at = b->dirat = -1;
	memcpy(name, file, n);
	strcpy(name + n, ".pag");
	b->pag = open(name, fl, mode);
	if (b->pag < 0) goto bad;
	strcpy(name + n, ".dir");
	b->dir = open(name, fl, mode);
	if (b->dir < 0 || fstat(b->dir, &st)) {
		int e = errno;
		if (b->dir >= 0) __close(b->dir);
		__close(b->pag);
		if (fl & O_CREAT && fl & O_EXCL) { strcpy(name + n, ".pag"); unlink(name); }
		errno = e;
		goto bad;
	}
	b->bits = st.st_size * 8;
	free(name);
	return b;
bad:
	free(name);
	free(b);
	return NULL;
}
DBM *dbm_open(const char *file, int fl, mode_t mode) { WHOLE(DBM *, dbm_open1(file, fl, mode)); }
void dbm_close(DBM *b) {
	__close(b->dir);
	__close(b->pag);
	free(b);
}
int dbm_error(DBM *b) { return b->err; }
int dbm_clearerr(DBM *b) { b->err = 0; return 0; }

static const datum none;
datum dbm_fetch(DBM *b, datum k) {
	long bit;
	unsigned mask;
	int i;
	if (seek(b, hash(k.dptr, k.dsize), &bit, &mask) || !(i = find(&b->p, k))) return none;
	datum v = pick(&b->p, i + 1);
	v.dptr = memcpy(b->key, v.dptr, v.dsize);
	return v;
}
int dbm_store(DBM *b, datum k, datum v, int how) {
	unsigned h = hash(k.dptr, k.dsize), mask;
	long bit;
	if (b->ro) { errno = EPERM; return fail(b); }
	if (k.dsize > PAGE || v.dsize > PAGE || k.dsize + v.dsize > PAGE - 6) { errno = EINVAL; return fail(b); }
	if (seek(b, h, &bit, &mask)) return -1;
	int i = find(&b->p, k);
	if (i && how != DBM_REPLACE) return 1;
	// k & v may be what dbm_fetch gave, but never point into the page
	if (i) cut(&b->p, i);
	if (room(b, h, k.dsize + v.dsize, bit, mask)) { b->at = -1; return -1; }
	put(&b->p, k, v);
	if (save(b->pag, &b->p, b->at)) { b->at = -1; return fail(b); }
	return 0;
}
int dbm_delete(DBM *b, datum k) {
	unsigned mask;
	long bit;
	int i;
	if (b->ro) { errno = EPERM; return fail(b); }
	if (seek(b, hash(k.dptr, k.dsize), &bit, &mask) || !(i = find(&b->p, k))) return -1;
	cut(&b->p, i);
	if (save(b->pag, &b->p, b->at)) { b->at = -1; return fail(b); }
	return 0;
}
datum dbm_nextkey(DBM *b) {
	struct stat st;
	if (fstat(b->pag, &st)) { fail(b); return none; }
	for (; b->next < st.st_size / PAGE; b->next++, b->pair = 0) {
		if (page(b, b->next)) return none;
		if (b->pair * 2 >= b->p.s[0]) continue;
		datum k = pick(&b->p, b->pair++ * 2 + 1);
		k.dptr = memcpy(b->key, k.dptr, k.dsize);
		return k;
	}
	return none;
}
datum dbm_firstkey(DBM *b) {
	b->next = b->pair = 0;
	return dbm_nextkey(b);
}
