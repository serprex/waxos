#include "wax.h"
#include <fcntl.h>
#include <limits.h>
#include <semaphore.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

// A named semaphore is a file in /dev/shm that's mapped, once in each process
int __shm_path(char *to, const char *pre, const char *name);
// Those that are open, & how often. A file that's mapped keeps its number. L_MAPS is for these too
typedef struct Open { struct Open *next; sem_t *s; dev_t dev; ino_t ino; unsigned n; } Open;
static Open *opens;

// Makes the file at path, with a semaphore in it from the start. Gives an errno
static int make(const char *path, mode_t mode, unsigned n) {
	static _Atomic int made;
	char new[64];
	sem_t s;
	int f, e = 0;
	snprintf(new, sizeof new, "/dev/shm/.sem.%ld.%d", (long)getpid(), made++);
	if ((f = open(new, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode & 0777)) < 0) return errno;
	sem_init(&s, 1, n);
	if (write(f, &s, sizeof s) != sizeof s || link(new, path)) e = errno;
	unlink(new);
	close(f);
	return e;
}
// Maps the one in file f, or gives where it is already
static sem_t *map(int f) {
	struct stat st;
	Open *o, *new;
	if (fstat(f, &st) || !(new = malloc(sizeof *new))) return MAP_FAILED;
	sem_t *s = mmap(NULL, sizeof *s, PROT_READ | PROT_WRITE, MAP_SHARED, f, 0), *mine = s;
	if (s != MAP_FAILED) {
		LOCK(L_MAPS);
		for (o = opens; o && (o->dev != st.st_dev || o->ino != st.st_ino); o = o->next) ;
		if (o) o->n++, s = o->s;
		else {
			*new = (Open){ opens, s, st.st_dev, st.st_ino, 1 };
			opens = new;
			new = NULL;
		}
		UNLOCK(L_MAPS);
		if (s != mine) munmap(mine, sizeof *mine);
	}
	free(new);
	return s;
}
sem_t *sem_open(const char *name, int flags, ...) {
	char path[NAME_MAX + 10];
	int f, was = errno, e = __shm_path(path, "sem.", name);
	unsigned n = 0;
	mode_t mode = 0;
	if (flags & O_CREAT) {
		va_list v;
		va_start(v, flags);
		mode = va_arg(v, mode_t);
		n = va_arg(v, unsigned);
		va_end(v);
		if (n > SEM_VALUE_MAX) e = EINVAL;
	}
	// another can make or remove it in between
	while (!e) {
		if (flags & O_CREAT) {
			e = make(path, mode, n);
			if (e && (e != EEXIST || flags & O_EXCL)) break;
			e = 0;
		}
		if ((f = open(path, O_RDWR | O_CLOEXEC)) >= 0) {
			sem_t *s = map(f);
			e = s == MAP_FAILED ? errno : 0;
			close(f);
			if (e) break;
			errno = was;
			return s;
		}
		if (errno != ENOENT || !(flags & O_CREAT)) e = errno;
	}
	errno = e;
	return SEM_FAILED;
}
int sem_close(sem_t *s) {
	Open **p = &opens, *o;
	LOCK(L_MAPS);
	while ((o = *p) && o->s != s) p = &o->next;
	int last = o && !--o->n;
	if (last) *p = o->next;
	UNLOCK(L_MAPS);
	if (!o) { errno = EINVAL; return -1; }
	if (!last) return 0;
	free(o);
	return munmap(s, sizeof *s);
}
int sem_unlink(const char *name) {
	char path[NAME_MAX + 10];
	int e = __shm_path(path, "sem.", name);
	return e ? __ret(e) : unlink(path);
}
