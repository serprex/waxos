// aio.h: threads that read & write. All regular files share one. Of others, each fd has one to read & one to write, as those can wait long.
// So what's asked for an fd is done in that order. A thread that has had nothing to do for a while ends.
// What has begun can't be cancelled
#include "wax.h"
#include "event.h"
#include <aio.h>
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int __time_of(clockid_t c, const struct timespec *t, long long *at); // in sem.c
enum { SYNC = 3 };          // __op, besides LIO_READ & LIO_WRITE
enum { IDLE = 1000000000 }; // ns
typedef struct Worker {
	struct Worker *next;
	int key;                 // fd * 2 + whether it writes, or -1 for regular files
	struct aiocb *now, *head, **tail;
	_Atomic int turn;        // changes when there's more
} Worker;
typedef struct { int left; struct sigevent e; } Group; // of lio_listio with LIO_NOWAIT
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER; // for all here
static Worker *workers;
static int busy;            // how many requests haven't ended
static _Atomic int done;    // changes when one ends

static void before(void) { pthread_mutex_lock(&lock); }
static void parent(void) { pthread_mutex_unlock(&lock); }
// It has none of the threads
static void child(void) {
	workers = NULL;
	busy = 0;
	lock = (pthread_mutex_t)PTHREAD_MUTEX_INITIALIZER;
}

static void hook(void) { pthread_atfork(before, parent, child); }

static int badevent(const struct sigevent *e) {
	return e->sigev_notify < SIGEV_SIGNAL || e->sigev_notify > SIGEV_THREAD || (e->sigev_notify == SIGEV_SIGNAL && (e->sigev_signo < 0 || e->sigev_signo >= NSIG_MAX));
}
static void tell(const struct sigevent *e) {
	if (e->sigev_notify == SIGEV_THREAD) __call_event(e, e->sigev_notify_attributes);
	else if (e->sigev_notify == SIGEV_SIGNAL && e->sigev_signo) {
		int was = errno;
		// with no room for the value it's still sent
		if (__queue(getpid(), e->sigev_signo, SI_ASYNCIO, e->sigev_value)) kill(getpid(), e->sigev_signo);
		errno = was;
	}
}
// n fewer to wait for
static void ungroup(Group *g, int n) {
	pthread_mutex_lock(&lock);
	int left = g->left -= n;
	pthread_mutex_unlock(&lock);
	if (left) return;
	tell(&g->e);
	free(g);
}
// c gave r, or error e. Once __err is set, c is the program's again
static void finish(struct aiocb *c, ssize_t r, int e) {
	struct sigevent ev = c->aio_sigevent;
	Group *g = c->__group;
	pthread_mutex_lock(&lock);
	busy--;
	c->__got = r;
	c->__err = e;
	done++;
	pthread_mutex_unlock(&lock);
	WAKE(&done, -1);
	tell(&ev);
	if (g) ungroup(g, 1);
}

static void run(Worker *w, struct aiocb *c) {
	int fd = c->aio_fildes, e;
	void *b = (void *)c->aio_buf;
	ssize_t r;
	errno = 0;
	if (c->__op == SYNC) r = c->__early ? (errno = c->__early, -1) : fsync(fd);
	else if (c->__op == LIO_READ) r = w->key < 0 ? pread(fd, b, c->aio_nbytes, c->aio_offset) : read(fd, b, c->aio_nbytes);
	else r = w->key < 0 && !(fcntl(fd, F_GETFL) & O_APPEND) ? pwrite(fd, b, c->aio_nbytes, c->aio_offset) : write(fd, b, c->aio_nbytes);
	e = r < 0 ? errno : 0;
	pthread_mutex_lock(&lock);
	w->now = NULL;
	// a sync that was asked for later fails too
	if (e) for (struct aiocb *s = w->head; s; s = s->__next) if (s->aio_fildes == fd) s->__early = e;
	pthread_mutex_unlock(&lock);
	finish(c, r, e);
}
static void *work(void *x) {
	Worker *w = x, **p = &workers;
	int idle = 0;
	pthread_mutex_lock(&lock);
	while (w->head || !idle) {
		struct aiocb *c = w->now = w->head;
		int turn = w->turn;
		if (c && !(w->head = c->__next)) w->tail = &w->head;
		pthread_mutex_unlock(&lock);
		if (c) run(w, c);
		else idle = __wax_thread_wait32(&w->turn, turn, __now(CLOCK_MONOTONIC) + IDLE) == ETIMEDOUT;
		pthread_mutex_lock(&lock);
	}
	while (*p != w) p = &(*p)->next;
	*p = w->next;
	pthread_mutex_unlock(&lock);
	free(w);
	__threads++;
	return NULL;
}
// The one for key, with the lock. NULL if there's no room
static Worker *worker(int key) {
	Worker *w = workers;
	while (w && w->key != key) w = w->next;
	if (w || !(w = calloc(1, sizeof *w))) return w;
	w->key = key;
	w->tail = &w->head;
	if (__quiet_thread(NULL, work, w)) { free(w); return NULL; }
	// as with a timer's, the program doesn't go on for it
	__threads--;
	w->next = workers;
	return workers = w;
}

static int ask(struct aiocb *c, int op, Group *g) {
	struct stat st;
	static pthread_once_t once = PTHREAD_ONCE_INIT;
	int fd = c->aio_fildes, fl = fcntl(fd, F_GETFL), e = 0;
	if (fl < 0 || (op != SYNC && (fl & O_ACCMODE) == (op == LIO_READ ? O_WRONLY : O_RDONLY)) || fstat(fd, &st)) e = EBADF;
	else if (badevent(&c->aio_sigevent)) e = EINVAL;
	else if (op == SYNC) e = S_ISREG(st.st_mode) ? 0 : EINVAL;
	else if (c->aio_nbytes > SSIZE_MAX || (S_ISREG(st.st_mode) && c->aio_offset < 0)) e = EINVAL;
	else if (S_ISDIR(st.st_mode)) e = EISDIR;
	if (!e) {
		c->__op = op;
		c->__early = 0;
		c->__group = g;
		c->__next = NULL;
		pthread_once(&once, hook);
		pthread_mutex_lock(&lock);
		Worker *w = busy < AIO_MAX ? worker(S_ISREG(st.st_mode) ? -1 : fd * 2 + op) : NULL;
		if (w) {
			busy++;
			c->__err = EINPROGRESS;
			*w->tail = c;
			w->tail = &c->__next;
			w->turn++;
			WAKE(&w->turn, 1);
		} else e = EAGAIN;
		pthread_mutex_unlock(&lock);
	}
	if (e) { c->__got = -1; c->__err = e; }
	return __ret(e);
}
int aio_read(struct aiocb *c) { return ask(c, LIO_READ, NULL); }
int aio_write(struct aiocb *c) { return ask(c, LIO_WRITE, NULL); }
int aio_fsync(int op, struct aiocb *c) { return op == O_SYNC ? ask(c, SYNC, NULL) : __ret(EINVAL); }
int aio_error(const struct aiocb *c) { return c->__err; }
ssize_t aio_return(struct aiocb *c) { return c->__got; }

// Waits till one of them has ended, or all with all
static int await(const struct aiocb *const l[], int n, int all, long long until) {
	int e = 0;
	while (1) {
		int seen = done, left = 0, some = 0;
		for (int i = 0; i < n; i++)
			if (l[i] && !(all && l[i]->aio_lio_opcode == LIO_NOP)) *(l[i]->__err == EINPROGRESS ? &left : &some) = 1;
		if (all ? !left : some) return 0;
		if (e && e != EAGAIN) return e == ETIMEDOUT ? EAGAIN : e;
		POINT(e, 0, __wax_thread_wait32(&done, seen, until));
	}
}
int aio_suspend(const struct aiocb *const l[], int n, const struct timespec *t) {
	long long until = 0;
	int e = t ? __time_of(CLOCK_MONOTONIC, t, &until) : 0;
	if (!e && t) until += __now(CLOCK_MONOTONIC);
	return __ret(e ? e : await(l, n, 0, until));
}

int aio_cancel(int fd, struct aiocb *c) {
	struct aiocb *out = NULL, *a;
	int r = AIO_ALLDONE;
	if (fcntl(fd, F_GETFD) < 0) return -1;
	pthread_mutex_lock(&lock);
	for (Worker *w = workers; w; w = w->next) {
		struct aiocb **p = &w->head;
		while ((a = *p))
			if (a->aio_fildes == fd && (!c || a == c)) { *p = a->__next; a->__next = out; out = a; }
			else p = &a->__next;
		w->tail = p;
		if (w->now && w->now->aio_fildes == fd && (!c || w->now == c)) r = AIO_NOTCANCELED;
	}
	pthread_mutex_unlock(&lock);
	if (out && r == AIO_ALLDONE) r = AIO_CANCELED;
	while ((a = out)) { out = a->__next; finish(a, -1, ECANCELED); }
	return r;
}

int lio_listio(int mode, struct aiocb *restrict const l[restrict], int n, struct sigevent *restrict ev) {
	Group *g = NULL;
	int e = 0, k = 0;
	if ((mode != LIO_WAIT && mode != LIO_NOWAIT) || n < 0 || n > AIO_LISTIO_MAX) return __ret(EINVAL);
	if (mode == LIO_NOWAIT && ev) {
		if (badevent(ev)) return __ret(EINVAL);
		if (!(g = malloc(sizeof *g))) return __ret(EAGAIN);
		*g = (Group){ n + 1, *ev };
	}
	for (int i = 0; i < n; i++) {
		struct aiocb *c = l[i];
		int op = c ? c->aio_lio_opcode : LIO_NOP;
		if (op == LIO_READ || op == LIO_WRITE) {
			if (!ask(c, op, g)) continue;
			if (e != EAGAIN) e = errno == EAGAIN ? EAGAIN : EIO;
		} else if (op != LIO_NOP) { c->__got = -1; c->__err = EINVAL; if (!e) e = EIO; }
		k++;
	}
	if (g) ungroup(g, k + 1);
	if (mode == LIO_NOWAIT) return __ret(e);
	k = await((const struct aiocb *const *)l, n, 1, 0);
	for (int i = 0; i < n && !e && !k; i++) if (l[i] && l[i]->aio_lio_opcode != LIO_NOP && l[i]->__err) e = EIO;
	return __ret(k ? k : e);
}
