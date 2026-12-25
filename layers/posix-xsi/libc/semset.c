// XSI's semaphores. A set is read, changed & written back with its file locked. What processes that ended have to undo is done by who looks next
#include "semset.h"
#include <stddef.h>
#include <string.h>
#include <sys/sem.h>
#include <time.h>
#include <unistd.h>
#include <stdarg.h>

#define MOST 256	// operations in one call
#define LARGEST 32767
#define LOOK 100	// ms. Nothing tells who waits that a process with something to undo has ended, so they look this often then

static int keep(int f, const Set *s) { return __ipc_put(f, s, offsetof(Set, rec) + s->nrec * sizeof *s->rec, 0); }
// keep, & all who wait look again
static int change(int f, const Set *s) { return __ipc_change(f, s, offsetof(Set, rec) + s->nrec * sizeof *s->rec, ".wait"); }

static void drop(Set *s, int i) { s->rec[i] = s->rec[--s->nrec]; }
static int find(const Set *s, int pid, int sem, int what) {
	int i = 0;
	while (i < s->nrec && (s->rec[i].pid != pid || s->rec[i].sem != sem || s->rec[i].what != what)) i++;
	return i;
}
// The record for these, made if there's none or if it's for one more that waits. Or RECS
static int record(Set *s, int pid, int sem, int what) {
	int i = what == UNDO ? find(s, pid, sem, what) : s->nrec;
	if (i < s->nrec || i == RECS) return i;
	s->rec[i].pid = pid, s->rec[i].sem = sem, s->rec[i].what = what, s->rec[i].add = 0;
	return s->nrec++;
}
// Takes set id, as it is once those that ended have undone theirs
static int hold(int id, Set *s, int *f) {
	int e = __ipc_hold(SEM, id, s, sizeof *s, f), undid = 0;
	if (e) return e;
	for (int i = 0; i < s->nrec;) {
		int pid = s->rec[i].pid, sem = s->rec[i].sem;
		if (__ipc_alive(pid)) { i++; continue; }
		if (s->rec[i].what == UNDO) {
			int v = s->sem[sem].val + s->rec[i].add;
			s->sem[sem].val = v < 0 ? 0 : v > LARGEST ? LARGEST : v;
			s->sem[sem].pid = pid;
			undid = 1;
		}
		drop(s, i);
	}
	if (undid && (e = change(*f, s))) __ipc_give(*f);
	return e;
}

int __semset(int id, Set *s) {
	int f, e = hold(id, s, &f);
	if (!e) __ipc_give(f);
	return e;
}
int semget(key_t key, int n, int flags) {
	Set s = { .h = { .kind = SEM, .key = key, .n = n > SEMS ? -1 : n } };
	return __ipc_get(&s.h, offsetof(Set, rec), flags);
}

// Does all of o on s. Gives an errno, or -1 when it has to wait for o[*at]
static int all_of(Set *s, const struct sembuf *o, int n, int *at) {
	int me = getpid(), r;
	for (int i = 0; i < n; i++) if (o[i].sem_num >= s->h.n) return EFBIG;
	for (int i = 0; i < n; i++) {
		int k = o[i].sem_num, add = o[i].sem_op, v = s->sem[k].val;
		if (add ? v + add < 0 : v) { *at = i; return o[i].sem_flg & IPC_NOWAIT ? EAGAIN : -1; }
		if (v + add > LARGEST) return ERANGE;
		s->sem[k].val += add;
		s->sem[k].pid = me;
		if (!add || !(o[i].sem_flg & SEM_UNDO)) continue;
		if ((r = record(s, me, k, UNDO)) == RECS) return ENOSPC;
		s->rec[r].add -= add;
		if (s->rec[r].add > LARGEST || s->rec[r].add < -LARGEST) return ERANGE;
		if (!s->rec[r].add) drop(s, r);
	}
	s->otime = time(NULL);
	return 0;
}
int semop(int id, struct sembuf *o, size_t n) {
	sigset_t old;
	Set s, new;
	int f, e, at, what = 0, waited = 0, woken = 0, was = errno, me = getpid();
	if (n > MOST) return __ret(E2BIG);
	__ipc_begin(&old);
	for (;;) {
		int ms = 0, w, r;
		if ((e = hold(id, &s, &f))) { if (waited && e == EINVAL) e = EIDRM; break; }
		// it no longer waits
		if (waited && (r = find(&s, me, o[at].sem_num, what)) < s.nrec) drop(&s, r);
		new = s;
		e = woken ? EINTR : all_of(&new, o, n, &at);
		if (e != -1) {
			if (!e) e = change(f, &new);
			else if (waited) keep(f, &s);
			__ipc_give(f);
			break;
		}
		what = o[at].sem_op ? MORE : ZERO;
		record(&s, me, o[at].sem_num, what);
		for (int i = 0; i < s.nrec; i++) if (s.rec[i].what == UNDO && s.rec[i].pid != me) ms = LOOK;
		if (!(e = __ipc_queue(&s.h, ".wait", &w)) && (e = keep(f, &s))) close(w);
		__ipc_give(f);
		if (e) break;
		woken = __ipc_nap(w, ms, &old, 0);
		waited = 1;
	}
	if (!e) errno = was;
	return __ipc_end(&old, e);
}

union semun { int val; struct semid_ds *buf; unsigned short *array; };
static int control(int id, int i, int cmd, union semun a, int *res) {
	Set s;
	int f, k, e = hold(id, &s, &f);
	if (e) return e;
	switch (cmd) {
	case GETVAL: case GETPID: case GETNCNT: case GETZCNT: case SETVAL:
		if (i < 0 || i >= s.h.n) e = EINVAL;
		else if (cmd == GETVAL) *res = s.sem[i].val;
		else if (cmd == GETPID) *res = s.sem[i].pid;
		else if (cmd != SETVAL) for (k = 0; k < s.nrec; k++) *res += s.rec[k].sem == i && s.rec[k].what == (cmd == GETNCNT ? MORE : ZERO);
		else if (a.val < 0 || a.val > LARGEST) e = ERANGE;
		else s.sem[i].val = a.val;
		break;
	case GETALL: for (k = 0; k < s.h.n; k++) a.array[k] = s.sem[k].val; break;
	case SETALL:
		for (k = 0; k < s.h.n; k++) if (a.array[k] > LARGEST) e = ERANGE; else s.sem[k].val = a.array[k];
		break;
	case IPC_STAT: *a.buf = (struct semid_ds){ __ipc_perm(&s.h), s.h.n, s.otime, s.h.ctime }; break;
	case IPC_SET:
		__ipc_set(&s.h, &a.buf->sem_perm);
		break;
	default: e = EINVAL;
	}
	if (!e && (cmd == SETVAL || cmd == SETALL || cmd == IPC_SET)) {
		// nobody undoes anything for a value that was set
		for (k = 0; k < s.nrec;) if (cmd != IPC_SET && s.rec[k].what == UNDO && (cmd == SETALL || s.rec[k].sem == i)) drop(&s, k); else k++;
		s.h.ctime = time(NULL);
		e = change(f, &s);
	}
	__ipc_give(f);
	return e;
}
int semctl(int id, int i, int cmd, ...) {
	sigset_t old;
	int e, res = 0;
	union semun a = { 0 };
	va_list l;
	va_start(l, cmd);
	if (cmd == SETVAL || cmd == SETALL || cmd == GETALL || cmd == IPC_SET || cmd == IPC_STAT) a = va_arg(l, union semun);
	va_end(l);
	__ipc_begin(&old);
	e = cmd == IPC_RMID ? __ipc_rid(SEM, id) : control(id, i, cmd, a, &res);
	return __ipc_end(&old, e) ? -1 : res;
}
