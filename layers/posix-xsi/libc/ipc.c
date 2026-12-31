// What XSI's semaphores, message queues & shared memory have in common. Each is read, changed & written back with its file locked
#include "ipc.h"
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

WAX(proc)(int pid, void *, int, int *);

// No handler runs while something is locked, as it could longjmp away, & no thread is cancelled
void __ipc_begin(sigset_t *old) {
	sigset_t all;
	sigfillset(&all);
	sigprocmask(SIG_BLOCK, &all, old);
	__nocancel++;
}
int __ipc_end(const sigset_t *old, int e) {
	__nocancel--;
	sigprocmask(SIG_SETMASK, old, NULL);
	return __ret(e);
}
int __ipc_alive(int pid) {
	int p[4], n;
	return pid == getpid() || (!__wax_proc(pid, p, sizeof p, &n) && p[0] == pid);
}

static const char *const kinds[] = { "sem", "msg", "shm" };
char *__ipc_path(char *b, int kind, int id, const char *what) {
	snprintf(b, PATH, "/dev/shm/sysv.%s.%d%s", kinds[kind], id, what);
	return b;
}
// Opens the file at path & locks it
static int take(const char *path, int flags, int *f) {
	struct flock l = { .l_type = F_WRLCK, .l_whence = SEEK_SET };
	if ((*f = open(path, O_RDWR | O_CLOEXEC | flags, 0600)) < 0) return errno;
	if (!fcntl(*f, F_OFD_SETLKW, &l)) return 0;
	int e = errno;
	close(*f);
	return e;
}
// Another thread may have forked, & the child has the file open too, so closing it isn't enough
void __ipc_give(int f) {
	struct flock l = { .l_type = F_UNLCK, .l_whence = SEEK_SET };
	fcntl(f, F_OFD_SETLK, &l);
	close(f);
}
int __ipc_put(int f, const void *p, size_t n, long long at) {
	ssize_t k = pwrite(f, p, n, at);
	return k == (ssize_t)n ? 0 : k < 0 ? errno : ENOSPC;
}

int __ipc_list(int kind, int flags, List *l, int *f) {
	char b[PATH];
	snprintf(b, sizeof b, "/dev/shm/sysv.%s", kinds[kind]);
	int e = take(b, flags, f);
	if (e) return e;
	memset(l, 0, sizeof *l);
	if (read(*f, l, sizeof *l) >= 0) return 0;
	e = errno;
	__ipc_give(*f);
	return e;
}
int __ipc_next(int kind, int id, int *next) {
	List l;
	int f, i, e = __ipc_list(kind, 0, &l, &f);
	if (e) return e == ENOENT ? ENODEV : e;
	__ipc_give(f);
	for (i = 0; i < l.n && l.at[i].id < id; i++) ;
	if (i == l.n) return ENOENT;
	*next = l.at[i].id;
	return 0;
}
int __ipc_hold(int kind, int id, void *p, size_t n, int *f) {
	char b[PATH];
	int e = id < 0 ? ENOENT : take(__ipc_path(b, kind, id, ""), 0, f);
	if (e) return e == ENOENT ? EINVAL : e;
	if (read(*f, p, n) >= (ssize_t)sizeof(Head) && ((Head *)p)->n) return 0;
	__ipc_give(*f);
	return EINVAL;
}

// Who waits has a fifo open, & something is put in that to wake them. Who waits later makes another. w is -1 if nobody does
static int waker(const Head *h, const char *what, int *w) {
	char b[PATH];
	*w = open(__ipc_path(b, h->kind, h->id, what), O_WRONLY | O_NONBLOCK | O_CLOEXEC);
	return *w >= 0 || errno == ENOENT || errno == ENXIO ? 0 : errno;
}
static void wake(const Head *h, const char *what, int w) {
	char b[PATH];
	write(w, "", 1);
	unlink(__ipc_path(b, h->kind, h->id, what));
	close(w);
}
int __ipc_change(int f, const void *p, size_t n, const char *what) {
	int w, e = waker(p, what, &w);
	if (e) return e;
	e = __ipc_put(f, p, n, 0);
	if (w < 0) return e;
	if (e) close(w); else wake(p, what, w);
	return e;
}
int __ipc_wakes(const Head *h, const char *what) {
	int w;
	if (waker(h, what, &w) || w < 0) return 0;
	wake(h, what, w);
	return 1;
}
int __ipc_queue(const Head *h, const char *what, int *w) {
	char b[PATH];
	if (mkfifo(__ipc_path(b, h->kind, h->id, what), 0600) && errno != EEXIST) return errno;
	return (*w = open(b, O_RDONLY | O_NONBLOCK | O_CLOEXEC)) < 0 ? errno : 0;
}
// Waits till w has something, or for ms, if that's not 0, & closes w. Gives EINTR if a signal came that old doesn't hold. Its handler hasn't
// run yet: that's for end. With can it gives ECANCELED if the thread was cancelled
int __ipc_nap(int w, int ms, const sigset_t *old, int can) {
	Sub s[2] = { { .type = 1, .id = __fd(w) }, { .id = CLOCK_MONOTONIC, .time = ms * 1000000ll } };
	Event got[2];
	sigset_t held, came;
	int n, e = 0;
	sigprocmask(SIG_BLOCK, NULL, &held);
	__nocancel -= can;
	if (!can || !__cancel || !__cancel(0)) {
		__wax_hold(*old, 0, &came);
		__wasi_poll_oneoff(s, got, ms ? 2 : 1, &n);
		__wax_hold(held, 0, &came);
	}
	if (can && __cancel && __cancel(0)) e = ECANCELED;
	__nocancel += can;
	close(w);
	sigpending(&came);
	// one that isn't caught ends no wait, but can have come since
	for (n = 1; n < NSIG_MAX && !e; n++) {
		struct sigaction a;
		if (sigismember(&came, n) && !sigismember(old, n) && !sigaction(n, NULL, &a) && a.sa_handler != SIG_DFL && a.sa_handler != SIG_IGN) e = EINTR;
	}
	return e;
}

static int make(List *l, Head *h, size_t n, int mode) {
	char b[PATH];
	int f, e;
	h->id = l->last;
	h->uid = h->cuid = geteuid();
	h->gid = h->cgid = getegid();
	h->mode = mode;
	h->ctime = time(NULL);
	if ((f = open(__ipc_path(b, h->kind, h->id, ""), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600)) < 0) return errno;
	e = __ipc_put(f, h, n, 0);
	close(f);
	if (e) { unlink(b); return e; }
	l->at[l->n].id = l->last++, l->at[l->n].key = h->key, l->at[l->n++].n = h->n;
	return 0;
}
int __ipc_get(Head *h, size_t n, int flags) {
	sigset_t old;
	List l;
	int f, i, e, id = -1;
	__ipc_begin(&old);
	// only looking for one leaves no list
	if (!(e = __ipc_list(h->kind, flags & IPC_CREAT || h->key == IPC_PRIVATE ? O_CREAT : 0, &l, &f))) {
		for (i = 0; i < l.n && (h->key == IPC_PRIVATE || l.at[i].key != h->key); i++) ;
		if (i < l.n) {
			if (flags & IPC_CREAT && flags & IPC_EXCL) e = EEXIST;
			else if (h->n < 0 || h->n > l.at[i].n) e = EINVAL;
			else id = l.at[i].id;
		} else if (h->key != IPC_PRIVATE && !(flags & IPC_CREAT)) e = ENOENT;
		else if (h->n <= 0) e = EINVAL;
		else if (l.n == IDS) e = ENOSPC;
		else if (!(e = make(&l, h, n, flags & 0777)) && !(e = __ipc_put(f, &l, sizeof l, 0))) id = h->id;
		__ipc_give(f);
	}
	return __ipc_end(&old, e) ? -1 : id;
}
int __ipc_remove(int kind, List *l, int f, int i) {
	static const char *const files[] = { ".wait", ".snd", ".rcv", "" };
	char b[PATH];
	Head h;
	int g, e = __ipc_hold(kind, l->at[i].id, &h, sizeof h, &g);
	if (e) return e;
	h.n = 0;
	e = __ipc_put(g, &h, sizeof h, 0);
	__ipc_give(g);
	if (e) return e;
	for (int k = 0; k < 4; k++) {
		if (*files[k]) __ipc_wakes(&h, files[k]);
		unlink(__ipc_path(b, h.kind, h.id, files[k]));
	}
	// they stay in order of their ids
	memmove(l->at + i, l->at + i + 1, (--l->n - i) * sizeof *l->at);
	return __ipc_put(f, l, sizeof *l, 0);
}
int __ipc_rid(int kind, int id) {
	List l;
	int f, i, e = __ipc_list(kind, 0, &l, &f);
	if (e) return e == ENOENT ? EINVAL : e;
	for (i = 0; i < l.n && l.at[i].id != id; i++) ;
	e = i == l.n ? EINVAL : __ipc_remove(kind, &l, f, i);
	__ipc_give(f);
	return e;
}

struct ipc_perm __ipc_perm(const Head *h) { return (struct ipc_perm){ h->uid, h->gid, h->cuid, h->cgid, h->mode }; }
void __ipc_set(Head *h, const struct ipc_perm *p) {
	h->uid = p->uid;
	h->gid = p->gid;
	h->mode = p->mode & 0777;
	h->ctime = time(NULL);
}
