// XSI's shared memory. A segment is two files: one says who has it attached, & the other is its memory, which shmat maps.
// All of it is done with the list locked, so fork can lock every segment at once
#include "shmseg.h"
#include <fcntl.h>
#include <stddef.h>
#include <sys/mman.h>
#include <sys/shm.h>
#include <time.h>
#include <unistd.h>

#define MOST (1 << 30)	// bytes in a segment
#define MINE 64
// What this process has attached. at is NULL for one that's free
static struct { char *at; int id; size_t n; } mine[MINE];

static int keep(int f, const Segment *s) { return __ipc_put(f, s, offsetof(Segment, proc) + s->nproc * sizeof *s->proc, 0); }
// Takes the segment at i in the list. Processes that ended no longer have it
static int hold(const List *l, int i, Segment *s, int *f) {
	int e = __ipc_hold(SHM, l->at[i].id, s, sizeof *s, f);
	if (e) return e;
	for (int k = 0; k < s->nproc;) if (__ipc_alive(s->proc[k].pid)) k++; else s->proc[k] = s->proc[--s->nproc];
	return 0;
}
static int where(const List *l, int id) {
	int i = 0;
	while (i < l->n && l->at[i].id != id) i++;
	return i;
}
// Takes the list. One that was removed stays in it, with n 0, while a process has it. Those that none has any more go now
static int list(List *l, int *lf) {
	Segment s;
	int f, e = __ipc_list(SHM, 0, l, lf);
	if (e) return e == ENOENT ? EINVAL : e;
	for (int i = 0; i < l->n;) {
		if (l->at[i].n || hold(l, i, &s, &f)) { i++; continue; }
		__ipc_give(f);
		if (s.nproc || __ipc_remove(SHM, l, *lf, i)) i++;
	}
	return 0;
}
// This process has it attached by more often. Gives an errno
static int count(Segment *s, int by) {
	int k = 0, me = getpid();
	while (k < s->nproc && s->proc[k].pid != me) k++;
	if (k == s->nproc) {
		if (by < 0) return 0;
		if (k == PROCS) return EMFILE;
		s->nproc++;
		s->proc[k].pid = me, s->proc[k].n = 0;
	}
	if (!(s->proc[k].n += by)) s->proc[k] = s->proc[--s->nproc];
	return 0;
}
static void count_all(const List *l, int by) {
	Segment s;
	int f;
	for (int k = 0; k < MINE; k++) {
		int i = mine[k].at ? where(l, mine[k].id) : l->n;
		if (i == l->n || hold(l, i, &s, &f)) continue;
		if (!count(&s, by)) keep(f, &s);
		__ipc_give(f);
	}
}
// See __attached in wax.h. fork's child has the list locked as we do, & gives it back once it's counted, so nobody sees it uncounted
static void moved(int when) {
	static _Thread_local sigset_t old;
	static _Thread_local int lf = -1;	// while it's forking
	List l;
	int k = 0, was = errno;
	if (when == 1 || when == 2) {
		if (lf < 0) return;
		pread(lf, &l, sizeof l, 0);
	} else {
		while (k < MINE && !mine[k].at) k++;
		if (k == MINE) return;
		__ipc_begin(&old);
		if (list(&l, &lf)) { lf = -1; __ipc_end(&old, 0); return; }
	}
	if (!when) return;
	if (when > 1) count_all(&l, when == 3 ? -1 : 1);
	if (when == 1) close(lf); else __ipc_give(lf);
	lf = -1;
	__ipc_end(&old, 0);
	errno = was;
}

int __shmseg(int id, Segment *s) {
	List l;
	int f, lf, i, e = list(&l, &lf);
	if (e) return e;
	i = where(&l, id);
	e = i == l.n ? EINVAL : hold(&l, i, s, &f);
	if (!e) __ipc_give(f);
	__ipc_give(lf);
	return e;
}
int shmget(key_t key, size_t n, int flags) {
	Segment s = { .h = { .kind = SHM, .key = key, .n = n > MOST ? -1 : (int)n }, .made = getpid() };
	sigset_t old;
	List l;
	int f;
	__ipc_begin(&old);
	if (!list(&l, &f)) __ipc_give(f);
	__ipc_end(&old, 0);
	return __ipc_get(&s.h, offsetof(Segment, proc), flags);
}

// Maps it at a, or anywhere if that's NULL. Its file is only made now
static int map(const Segment *s, char *a, int flags, char **r) {
	char b[PATH];
	int f, e = 0;
	if (a) {
		if (flags & SHM_RND) a -= (uintptr_t)a % SHMLBA;
		if (!a || (uintptr_t)a % SHMLBA) return EINVAL;
		// it can't take the place of what's mapped there, which is all that msync works for
		for (size_t k = 0; k < (size_t)s->h.n; k += SHMLBA) if (!msync(a + k, 1, MS_ASYNC)) return EINVAL;
	}
	if ((f = open(__ipc_path(b, SHM, s->h.id, ".data"), O_RDWR | O_CREAT | O_CLOEXEC, 0600)) < 0) return errno;
	if (ftruncate(f, s->h.n)) e = ENOMEM;
	else if ((*r = mmap(a, s->h.n, flags & SHM_RDONLY ? PROT_READ : PROT_READ | PROT_WRITE, MAP_SHARED | (a ? MAP_FIXED : 0), f, 0)) == MAP_FAILED) e = errno;
	close(f);
	return e;
}
void *shmat(int id, const void *a, int flags) {
	sigset_t old;
	List l;
	Segment s;
	char *r;
	int f, lf, e, was = errno;
	__ipc_begin(&old);
	if (!(e = list(&l, &lf))) {
		int i = where(&l, id), k = 0;
		while (k < MINE && mine[k].at) k++;
		if (i == l.n || !l.at[i].n) e = EINVAL;
		else if (k == MINE) e = EMFILE;
		else if (!(e = hold(&l, i, &s, &f))) {
			if (!(e = count(&s, 1)) && !(e = map(&s, (char *)a, flags, &r))) {
				s.last = getpid();
				s.atime = time(NULL);
				if ((e = keep(f, &s))) munmap(r, s.h.n);
				else {
					mine[k].at = r, mine[k].id = id, mine[k].n = s.h.n;
					__attached = moved;
				}
			}
			__ipc_give(f);
		}
		__ipc_give(lf);
	}
	if (!e) errno = was;
	return __ipc_end(&old, e) ? SHM_FAILED : r;
}
int shmdt(const void *a) {
	sigset_t old;
	List l;
	Segment s;
	int f, lf, e, was = errno;
	__ipc_begin(&old);
	if (!(e = list(&l, &lf))) {
		int k = 0, i;
		while (k < MINE && (!a || mine[k].at != a)) k++;
		if (k == MINE) e = EINVAL;
		else if (munmap(mine[k].at, mine[k].n)) e = errno;
		else {
			mine[k].at = NULL;
			i = where(&l, mine[k].id);
			if (i < l.n && !(e = hold(&l, i, &s, &f))) {
				count(&s, -1);
				s.last = getpid();
				s.dtime = time(NULL);
				e = keep(f, &s);
				__ipc_give(f);
				if (!e && !s.nproc && !l.at[i].n) e = __ipc_remove(SHM, &l, lf, i);
			}
		}
		__ipc_give(lf);
	}
	if (!e) errno = was;
	return __ipc_end(&old, e);
}

static int control(List *l, int lf, int i, int cmd, struct shmid_ds *d) {
	char b[PATH];
	Segment s;
	unsigned all = 0;
	int f, e = hold(l, i, &s, &f);
	if (e) return e;
	if (cmd == IPC_STAT) {
		for (int k = 0; k < s.nproc; k++) all += s.proc[k].n;
		*d = (struct shmid_ds){ __ipc_perm(&s.h), s.h.n, s.last, s.made, all, s.atime, s.dtime, s.h.ctime };
	} else if (cmd == IPC_SET) {
		__ipc_set(&s.h, &d->shm_perm);
		e = keep(f, &s);
	} else if (cmd != IPC_RMID) e = EINVAL;
	else {
		// who has it mapped keeps the memory
		unlink(__ipc_path(b, SHM, s.h.id, ".data"));
		if (s.nproc) {
			s.h.key = l->at[i].key = IPC_PRIVATE;
			l->at[i].n = 0;
			if (!(e = keep(f, &s))) e = __ipc_put(lf, l, sizeof *l, 0);
		}
	}
	__ipc_give(f);
	return e || cmd != IPC_RMID || s.nproc ? e : __ipc_remove(SHM, l, lf, i);
}
int shmctl(int id, int cmd, struct shmid_ds *d) {
	sigset_t old;
	List l;
	int lf, e;
	__ipc_begin(&old);
	if (!(e = list(&l, &lf))) {
		int i = where(&l, id);
		e = i == l.n || !l.at[i].n ? EINVAL : control(&l, lf, i, cmd, d);
		__ipc_give(lf);
	}
	return __ipc_end(&old, e);
}
