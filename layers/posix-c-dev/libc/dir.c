// Dirs. A place in one counts . & .., which the host leaves out
#include "wax.h"
#include "dir.h"
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

DIR *fdopendir(int fd) {
	int h = __fd(fd);
	if (h < 0 || !__isdir(h)) { errno = h < 0 ? EBADF : ENOTDIR; return NULL; }
	DIR *d = malloc(sizeof *d);
	if (!d) return NULL;
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	d->fd = fd;
	d->next = *__dirat(h);
	d->at = d->len = 0;
	return d;
}
DIR *opendir(const char *p) {
	int fd = __open(p, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return NULL;
	DIR *d = fdopendir(fd);
	if (!d) __close(fd);
	return d;
}
struct dirent *readdir(DIR *d) {
	if (d->next < 2) {
		d->e.d_ino = 1;
		d->e.d_type = DT_DIR;
		strcpy(d->e.d_name, d->next++ ? ".." : ".");
		return &d->e;
	}
	for (;;) {
		char *p = d->b + d->at;
		int left = d->len - d->at, n = left >= 24 ? *(int *)(p + 16) : 0;
		if (left >= 24 && left >= 24 + n) {
			d->next = *(long long *)p + 2;
			d->e.d_ino = *(unsigned long long *)(p + 8);
			// WASI has no type for a fifo
			d->e.d_type = p[20] ? p[20] : DT_FIFO;
			if (n > 255) n = 255;
			memcpy(d->e.d_name, p + 24, n);
			d->e.d_name[n] = 0;
			d->at += 24 + *(int *)(p + 16);
			return &d->e;
		}
		// less than a full buffer was the last of it
		if (d->len && d->len < (int)sizeof d->b) return NULL;
		d->at = 0;
		int e = __wasi_fd_readdir(__fd(d->fd), d->b, sizeof d->b, d->next - 2, &d->len);
		if (e) { d->len = 0; errno = e; return NULL; }
		if (!d->len) return NULL;
	}
}
int readdir_r(DIR *restrict d, struct dirent *restrict e, struct dirent **restrict res) {
	static Lock lock;
	int was = errno;
	TAKE(&lock);
	errno = 0;
	struct dirent *p = readdir(d);
	int r = errno;
	if (p) *e = *p;
	GIVE(&lock);
	errno = was;
	*res = p ? e : NULL;
	return r;
}
int closedir(DIR *d) {
	int r = __close(d->fd);
	free(d);
	return r;
}
void rewinddir(DIR *d) { d->next = d->at = d->len = 0; }
int dirfd(DIR *d) { return d->fd; }

ssize_t posix_getdents(int fd, void *b, size_t n, int fl) {
	int h = __fd(fd), was = errno;
	if (h < 0) { errno = EBADF; return -1; }
	if (!__isdir(h)) { errno = ENOTDIR; return -1; }
	// types are always there
	if (fl & ~DT_FORCE_TYPE) { errno = EINVAL; return -1; }
	DIR d;
	d.fd = fd;
	d.next = *__dirat(h);
	d.at = d.len = 0;
	size_t at = 0;
	for (;;) {
		errno = 0;
		struct dirent *e = readdir(&d);
		if (!e) {
			if (errno && !at) return -1;
			break;
		}
		size_t len = strlen(e->d_name) + 1, all = (offsetof(struct posix_dent, d_name) + len + 7) & ~7u;
		if (all > n - at) {
			if (!at) { errno = EINVAL; return -1; }
			break;
		}
		struct posix_dent *p = (struct posix_dent *)((char *)b + at);
		p->d_ino = e->d_ino;
		p->d_reclen = all;
		p->d_type = e->d_type;
		memcpy(p->d_name, e->d_name, len);
		at += all;
		*__dirat(h) = d.next;
	}
	errno = was;
	return at;
}

int alphasort(const struct dirent **a, const struct dirent **b) { return strcoll((*a)->d_name, (*b)->d_name); }
int scandir(const char *p, struct dirent ***out, int (*want)(const struct dirent *), int (*cmp)(const struct dirent **, const struct dirent **)) {
	DIR *d = opendir(p);
	struct dirent *e, **v = NULL;
	int n = 0, cap = 0, was = errno, err;
	if (!d) return -1;
	while (errno = 0, e = readdir(d)) {
		if (want && !want(e)) continue;
		if (n == cap) {
			struct dirent **t = realloc(v, (cap = cap * 2 + 16) * sizeof *t);
			if (!t) break;
			v = t;
		}
		size_t size = offsetof(struct dirent, d_name) + strlen(e->d_name) + 1;
		if (!(v[n] = malloc(size))) break;
		memcpy(v[n++], e, size);
	}
	err = errno;
	closedir(d);
	if (err) {
		while (n) free(v[--n]);
		free(v);
		errno = err;
		return -1;
	}
	errno = was;
	if (cmp && n) qsort(v, n, sizeof *v, (int (*)(const void *, const void *))cmp);
	*out = v;
	return n;
}
