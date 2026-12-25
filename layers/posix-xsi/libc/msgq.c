// XSI's message queues. A queue is a file, & its messages are in it
#include "msgq.h"
#include <stdlib.h>
#include <string.h>
#include <sys/msg.h>
#include <time.h>
#include <unistd.h>

#define BYTES 16384	// the most in a queue, & so in a message
#define MSGS 1024	// the most messages in one, as they can be empty

int __msgq(int id, Queue *q, int *waits) {
	int f, e = __ipc_hold(MSG, id, q, sizeof *q, &f);
	if (e) return e;
	// this wakes them, & they wait again
	*waits = __ipc_wakes(&q->h, ".snd") + 2 * __ipc_wakes(&q->h, ".rcv");
	__ipc_give(f);
	return 0;
}
int msgget(key_t key, int flags) {
	Queue q = { .h = { .kind = MSG, .key = key, .n = 1 }, .most = BYTES };
	return __ipc_get(&q.h, sizeof q, flags);
}

// Takes the queue, with its messages if n has room for them. waited: it was there before
static int hold(int id, Queue *q, size_t n, int *f, int waited) {
	int e = __ipc_hold(MSG, id, q, n, f);
	return e == EINVAL && waited ? EIDRM : e;
}
// Gives the queue back, & waits till another does something about what
static int rest(const Queue *q, int f, const char *what, const sigset_t *old) {
	int w, e = __ipc_queue(&q->h, what, &w);
	__ipc_give(f);
	return e ? e : __ipc_nap(w, 0, old, 1);
}

static int put(int f, Queue *q, long type, const char *p, int n) {
	long long at = sizeof *q + q->num * sizeof(Msg) + q->bytes;
	Msg m = { type, n };
	int e = __ipc_put(f, &m, sizeof m, at);
	if (!e && n) e = __ipc_put(f, p, n, at + sizeof m);
	if (e) return e;
	q->num++;
	q->bytes += n;
	q->sent = getpid();
	q->stime = time(NULL);
	// it's only there with this
	return __ipc_change(f, q, sizeof *q, ".rcv");
}
int msgsnd(int id, const void *p, size_t n, int flags) {
	sigset_t old;
	Queue q;
	long type;
	int f, e, waited = 0, was = errno;
	if (__cancel) __cancel(1);
	memcpy(&type, p, sizeof type);
	if (type < 1 || n > BYTES) return __ret(EINVAL);
	__ipc_begin(&old);
	while (!(e = hold(id, &q, sizeof q, &f, waited))) {
		int fits = q.bytes + (int)n <= q.most && q.num < MSGS;
		if (fits || flags & IPC_NOWAIT) {
			e = fits ? put(f, &q, type, (const char *)p + sizeof type, n) : EAGAIN;
			__ipc_give(f);
			break;
		}
		if ((e = rest(&q, f, ".snd", &old))) break;
		waited = 1;
	}
	if (!e) errno = was;
	return __ipc_end(&old, e);
}

// Where the message of this type is, or NULL
static char *find(const Queue *q, char *p, long type) {
	char *best = NULL;
	Msg m, b;
	for (int i = 0; i < q->num; i++, p += sizeof m + m.n) {
		memcpy(&m, p, sizeof m);
		if (type >= 0 ? !type || m.type == type : m.type <= -(long long)type && (!best || m.type < b.type)) best = p, b = m;
		if (best && type >= 0) break;
	}
	return best;
}
static int get(int f, Queue *q, char *at, void *p, size_t n, int flags, int *got) {
	char *end = (char *)(q + 1) + q->num * sizeof(Msg) + q->bytes;
	long type;
	Msg m;
	memcpy(&m, at, sizeof m);
	if ((size_t)m.n > n && !(flags & MSG_NOERROR)) return E2BIG;
	*got = (size_t)m.n > n ? (int)n : m.n;
	type = m.type;
	memcpy(p, &type, sizeof type);
	memcpy((char *)p + sizeof type, at + sizeof m, *got);
	memmove(at, at + sizeof m + m.n, end - (at + sizeof m + m.n));
	q->num--;
	q->bytes -= m.n;
	q->got = getpid();
	q->rtime = time(NULL);
	return __ipc_change(f, q, sizeof *q + q->num * sizeof(Msg) + q->bytes, ".snd");
}
ssize_t msgrcv(int id, void *p, size_t n, long type, int flags) {
	sigset_t old;
	size_t all = sizeof(Queue) + MSGS * sizeof(Msg) + BYTES;
	int f, e, got = 0, waited = 0, was = errno;
	if (__cancel) __cancel(1);
	Queue *q = malloc(all);
	if (!q) return -1;
	__ipc_begin(&old);
	while (!(e = hold(id, q, all, &f, waited))) {
		char *at = find(q, (char *)(q + 1), type);
		if (at || flags & IPC_NOWAIT) {
			e = at ? get(f, q, at, p, n, flags, &got) : ENOMSG;
			__ipc_give(f);
			break;
		}
		if ((e = rest(q, f, ".rcv", &old))) break;
		waited = 1;
	}
	free(q);
	if (!e) errno = was;
	return __ipc_end(&old, e) ? -1 : got;
}

static int control(int id, int cmd, struct msqid_ds *d) {
	Queue q;
	int f, e = __ipc_hold(MSG, id, &q, sizeof q, &f);
	if (e) return e;
	if (cmd == IPC_STAT) *d = (struct msqid_ds){ __ipc_perm(&q.h), q.num, q.most, q.sent, q.got, q.stime, q.rtime, q.h.ctime };
	else if (cmd != IPC_SET || d->msg_qbytes > BYTES) e = EINVAL;
	else {
		__ipc_set(&q.h, &d->msg_perm);
		q.most = d->msg_qbytes;
		e = __ipc_change(f, &q, sizeof q, ".snd");
	}
	__ipc_give(f);
	return e;
}
int msgctl(int id, int cmd, struct msqid_ds *d) {
	sigset_t old;
	__ipc_begin(&old);
	return __ipc_end(&old, cmd == IPC_RMID ? __ipc_rid(MSG, id) : control(id, cmd, d));
}
