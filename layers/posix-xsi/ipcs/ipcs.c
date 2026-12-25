// ipcs [-qms] [-a|-bcopt]: message queues, shared memory & semaphores
#include "../libc/msgq.h"
#include "../libc/semset.h"
#include "../libc/shmseg.h"
#include <grp.h>
#include <locale.h>
#include <pwd.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static void user(int id) {
	struct passwd *p = getpwuid(id);
	if (p) printf(" %-8s", p->pw_name); else printf(" %-8d", id);
}
static void group(int id) {
	struct group *g = getgrgid(id);
	if (g) printf(" %-8s", g->gr_name); else printf(" %-8d", id);
}
static void when(long long t) {
	time_t at = t;
	struct tm *m = localtime(&at);
	if (t) printf(" %2d:%2.2d:%2.2d", m->tm_hour, m->tm_min, m->tm_sec); else printf(" no-entry");
}
static int b, c, o, p, t;	// the options

// The headings, or that there's none of a kind yet. more: those only this kind has
static void heads(int kind, int e, const char *more) {
	static const char *const none[] = { "Semaphore", "Message Queue", "Shared Memory" }, *const names[] = { "Semaphores", "Message Queues", "Shared Memory" };
	if (e == ENODEV) { printf("%s facility not in system.\n", none[kind]); return; }
	printf("T %10s %-10s %-11s %-8s %-8s", "ID", "KEY", "MODE", "OWNER", "GROUP");
	if (c) printf(" %-8s %-8s", "CREATOR", "CGROUP");
	// each has the letter of its option first
	for (; *more; more += strcspn(more, " "), more += *more == ' ') {
		int n = strcspn(more, " ") - 1;
		if (*more == 'b' ? b : *more == 'o' ? o : *more == 'p' ? p : t) printf(" %*.*s", *more == 't' ? 8 : 10, n, more + 1);
	}
	printf("%s\n%s:\n", t ? "    CTIME" : "", names[kind]);
}
static void head(const Head *h, int s, int r) {
	printf("%c %10d 0x%-8x %c%c", "sqm"[h->kind], h->id, h->key, s ? 'S' : '-', r ? 'R' : '-');
	for (int k = 6; k >= 0; k -= 3) printf("%c%c-", h->mode >> k & 4 ? 'r' : '-', h->mode >> k & 2 ? h->kind == SEM ? 'a' : 'w' : '-');
	user(h->uid);
	group(h->gid);
	if (c) user(h->cuid), group(h->cgid);
}
static void number(int on, int n) { if (on) printf(" %10d", n); }
static void times(long long x, long long y, int two, long long z) {
	if (!t) return;
	when(x);
	if (two) when(y);
	when(z);
}
static int kind(int kind, const char *more) {
	int id = 0, e = __ipc_next(kind, 0, &id), waits;
	heads(kind, e, more);
	for (; !e; e = __ipc_next(kind, id + 1, &id)) {
		// one can go meanwhile
		if (kind == SEM) {
			Set s;
			if (__semset(id, &s)) continue;
			head(&s.h, 0, 0);
			number(b, s.h.n);
			times(s.otime, 0, 0, s.h.ctime);
		} else if (kind == MSG) {
			Queue q;
			if (__msgq(id, &q, &waits)) continue;
			head(&q.h, waits & 1, waits & 2);
			number(o, q.bytes), number(o, q.num), number(b, q.most), number(p, q.sent), number(p, q.got);
			times(q.stime, q.rtime, 1, q.h.ctime);
		} else {
			Segment s;
			if (__shmseg(id, &s)) continue;
			head(&s.h, 0, 0);
			number(o, s.nproc), number(b, s.h.n), number(p, s.made), number(p, s.last);
			times(s.atime, s.dtime, 1, s.h.ctime);
		}
		putchar('\n');
	}
	return e != ENOENT && e != ENODEV;
}
int main(int argc, char **argv) {
	int k, q = 0, m = 0, s = 0, bad = 0;
	char now[99];
	time_t at = time(NULL);
	while ((k = getopt(argc, argv, "qmsabcopt")) != -1) switch (k) {
	case 'q': q = 1; break;
	case 'm': m = 1; break;
	case 's': s = 1; break;
	case 'a': b = c = o = p = t = 1; break;
	case 'b': b = 1; break;
	case 'c': c = 1; break;
	case 'o': o = 1; break;
	case 'p': p = 1; break;
	case 't': t = 1; break;
	default: bad = 1;
	}
	if (bad || optind < argc) { fputs("usage: ipcs [-qms] [-a|-bcopt]\n", stderr); return 2; }
	if (!q && !m && !s) q = m = s = 1;
	strftime(now, sizeof now, "%a %b %e %H:%M:%S %Z %Y", localtime(&at));
	printf("IPC status from waxos as of %s\n", now);
	if (q) bad |= kind(MSG, "oCBYTES oQNUM bQBYTES pLSPID pLRPID tSTIME tRTIME");
	if (m) bad |= kind(SHM, "oNATTCH bSEGSZ pCPID pLPID tATIME tDTIME");
	if (s) bad |= kind(SEM, "bNSEMS tOTIME");
	return fflush(stdout) || bad;
}
