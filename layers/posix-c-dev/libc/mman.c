#include <sys/mman.h>
#include <sys/stat.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "wax.h"

// k1 changes what pages of our memory are, but not how much there is. So mmap gets whole pages from malloc, & those that are unmapped are
// for the next mmap. A bit for each page of 64 KiB says whether it's from here, & whether it's mapped
static unsigned ours[PAGESIZE / 32], used[PAGESIZE / 32];
static unsigned top;   // after the last of ours
WAX(mmap)(void *, unsigned, int, int, long long);
WAX(msync)(int);
// As in layers/os/layout.wa: how a page can't be used, & what else than a file there can be
enum { NOWRITE = 1, NOUSE = 2 };
enum { KEEP = -1, OWN = -2, NEW = -3 };

static int bit(const unsigned *b, unsigned i) { return b[i / 32] >> i % 32 & 1; }
static void set(unsigned *b, unsigned i, unsigned n, int v) {
	for (; n--; i++) if (v) b[i / 32] |= 1u << i % 32; else b[i / 32] &= ~(1u << i % 32);
}
// whether all of them are mapped
static int all(unsigned i, unsigned n) {
	while (n && bit(used, i)) i++, n--;
	return !n;
}
static unsigned pages(size_t n) { return n / PAGESIZE + !!(n % PAGESIZE); }
// whether n bytes at a, which starts a page, are all in 4 GiB
static int fits(const void *a, size_t n) {
	unsigned i = (uintptr_t)a / PAGESIZE;
	return !((uintptr_t)a % PAGESIZE) && pages(n) <= PAGESIZE - i;
}
static int how(int prot) { return prot & PROT_WRITE ? 0 : prot & PROT_READ ? NOWRITE : NOUSE; }
static char *at(unsigned i) { return (char *)(uintptr_t)(i * PAGESIZE); }

// With no page tables, k1 has pages for this past the end of our memory, in place of those from malloc: all from HIGH on, where no memory gets to there.
// The last one stays free, so what's after a map isn't 0
enum { HIGH = 0x4000 };   // MAXPAGES in kernel/blocks.wa
static int high = -1;   // whether k1 is like that, once that's known
static void look(void) {
	high = __asm__(unsigned, "memory.size") <= HIGH && !__wax_mmap(at(HIGH), PAGESIZE, NOUSE, OWN, 0);
	if (!high) return;
	top = PAGESIZE - 1;
	set(ours, HIGH, top - HIGH, 1);
}
// the first of n pages, or 0
static unsigned find(unsigned n) {
	unsigned i, k = 0;
	if (high < 0) look();
	for (i = 0; i < top; i++) {
		if (!k && !(i % 32) && !(ours[i / 32] & ~used[i / 32])) { i += 31; continue; }
		k = bit(ours, i) && !bit(used, i) ? k + 1 : 0;
		if (k == n) return i + 1 - n;
	}
	char *p = n < PAGESIZE / 2 && !high ? aligned_alloc(PAGESIZE, n * PAGESIZE) : NULL;
	if (!p) return 0;
	i = (uintptr_t)p / PAGESIZE;
	set(ours, i, n, 1);
	if (i + n > top) top = i + n;
	return i;
}
// Private pages: 0s, or a copy of what the file has now. Gives an errno
static int copy(char *p, unsigned n, int prot, int fd, off_t off) {
	int e = __wax_mmap(p, n * PAGESIZE, 0, OWN, 0), got;
	unsigned long long k = 0, all = n * (unsigned long long)PAGESIZE;
	if (e) return e;
	memset(p, 0, all);
	if (fd < 0) return how(prot) ? __wax_mmap(p, all, how(prot), KEEP, 0) : 0;
	do {
		Iovec v = { p + k, all - k };
		if ((e = __wasi_fd_pread(fd, &v, 1, off + k, &got))) return e;
		k += got;
	} while (got && k < all);
	// what's wholly past its end can't be used, unless this gives ENOTSUP
	unsigned have = pages(k);
	if (have < n && (e = __wax_mmap(p + have * PAGESIZE, (n - have) * PAGESIZE, NOUSE, KEEP, 0)) && e != ENOTSUP) return e;
	return have && how(prot) ? __wax_mmap(p, have * PAGESIZE, how(prot), KEEP, 0) : 0;
}
static int map(void **r, void *a, size_t len, int prot, int flags, int fd, off_t off) {
	int share = flags & MAP_SHARED, e;
	unsigned n = pages(len), i;
	if (!len || share == !!(flags & MAP_PRIVATE)) return EINVAL;
	if (prot & ~(PROT_READ | PROT_WRITE)) return ENOTSUP;
	if (flags & MAP_ANONYMOUS) fd = -1, off = 0;
	else {
		struct stat s;
		int f = fcntl(fd, F_GETFL);
		if (f < 0) return EBADF;
		if (fstat(fd, &s)) return errno;
		if (!S_ISREG(s.st_mode)) return ENODEV;
		f &= O_ACCMODE;
		if (f == O_WRONLY || share && prot & PROT_WRITE && f != O_RDWR) return EACCES;
		if (off % PAGESIZE) return EINVAL;
		if (off < 0) return ENXIO;
		if (off > LLONG_MAX - (long long)len) return EOVERFLOW;
		// no file is longer than 4 GiB
		if (share && off + len > 1LL << 32) return ENXIO;
		fd = __fd(fd);
	}
	LOCK(L_MAPS);
	if (flags & MAP_FIXED) {
		i = (uintptr_t)a / PAGESIZE;
		e = 0;
		if ((uintptr_t)a % PAGESIZE) e = EINVAL;
		else if (!fits(a, len)) e = ENOMEM;
		else for (unsigned k = 0; k < n; k++) if (!bit(ours, i + k)) e = EINVAL;
	} else e = (i = find(n)) ? 0 : ENOMEM;
	if (!e) {
		char *p = *r = at(i);
		e = share ? __wax_mmap(p, n * PAGESIZE, how(prot), fd < 0 ? NEW : fd, off) : copy(p, n, prot, fd, off);
		set(used, i, n, !e);
		if (e) __wax_mmap(p, n * PAGESIZE, NOUSE, OWN, 0);
	}
	UNLOCK(L_MAPS);
	return e;
}
void *mmap(void *a, size_t len, int prot, int flags, int fd, off_t off) {
	void *r;
	int was = errno, e = map(&r, a, len, prot, flags, fd, off);
	errno = e ? e : was;
	return e ? MAP_FAILED : r;
}

int munmap(void *a, size_t len) {
	unsigned i = (uintptr_t)a / PAGESIZE, end = i + pages(len), k;
	int e = 0;
	if (!len || !fits(a, len)) { errno = EINVAL; return -1; }
	LOCK(L_MAPS);
	if (end > top) end = top;
	for (; i < end && !e; i = k) {
		for (k = i; k < end && bit(used, k); k++) ;
		if (k == i) { k++; continue; }
		// they stay as they are if it can't do that
		e = __wax_mmap(at(i), (k - i) * PAGESIZE, NOUSE, OWN, 0);
		if (e == ENOTSUP) e = 0;
		if (!e) set(used, i, k - i, 0);
	}
	UNLOCK(L_MAPS);
	return __ret(e);
}
int mprotect(void *a, size_t len, int prot) {
	unsigned n = pages(len);
	int e = 0;
	if ((uintptr_t)a % PAGESIZE) e = EINVAL;
	else if (prot & ~(PROT_READ | PROT_WRITE)) e = ENOTSUP;
	else if (n) {
		LOCK(L_MAPS);
		e = fits(a, len) && all((uintptr_t)a / PAGESIZE, n) ? __wax_mmap(a, n * PAGESIZE, how(prot), KEEP, 0) : ENOMEM;
		UNLOCK(L_MAPS);
	}
	return __ret(e);
}
int msync(void *a, size_t len, int flags) {
	int e = 0, how = flags & ~MS_INVALIDATE;
	if ((uintptr_t)a % PAGESIZE || how != MS_ASYNC && how != MS_SYNC) e = EINVAL;
	else {
		LOCK(L_MAPS);
		if (!fits(a, len) || !all((uintptr_t)a / PAGESIZE, pages(len))) e = ENOMEM;
		UNLOCK(L_MAPS);
	}
	if (!e) POINT(e, 1, __wax_msync(how == MS_SYNC));
	return __ret(e);
}

// Shared memory objects & named semaphores are files in /dev/shm. Puts the path of one there. Gives an errno
int __shm_path(char *to, const char *pre, const char *name) {
	while (*name == '/') name++;
	size_t n = strlen(name);
	if (!n || strchr(name, '/') || !strcmp(name, ".") || !strcmp(name, "..")) return EINVAL;
	if (n + strlen(pre) > NAME_MAX) return ENAMETOOLONG;
	strcpy(to, "/dev/shm/");
	strcat(to, pre);
	strcat(to, name);
	return 0;
}
int shm_open(const char *name, int flags, mode_t mode) {
	char path[NAME_MAX + 10];
	int e = __shm_path(path, "", name);
	return e ? __ret(e) : open(path, flags | O_CLOEXEC, mode & 0777);
}
int shm_unlink(const char *name) {
	char path[NAME_MAX + 10];
	int e = __shm_path(path, "", name);
	return e ? __ret(e) : unlink(path);
}
