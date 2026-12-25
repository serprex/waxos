# msgget, msgsnd, msgrcv & msgctl, & what ipcs & ipcrm do with their queues
filt='sed 1d'
ok 0 'Message Queue facility not in system.\n' ipcs -q
filt=
cat >t.c <<'X'
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/msg.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s, errno %d\n", __LINE__, #e, errno); bad = 1; } while (0)
#define FAILS(e, n) T((errno = 0, (e)) == -1 && errno == (n))
#define ROUNDS 1000
static int id;
static struct { long type; char text[20000]; } m;
static int send(long type, const char *s, int flags) { m.type = type; strcpy(m.text, s); return msgsnd(id, &m, strlen(s), flags); }
static int is(long want, long type, const char *s) {
	memset(m.text, 0, 100);
	int n = msgrcv(id, &m, 100, want, IPC_NOWAIT);
	return n == (int)strlen(s) && m.type == type && !strcmp(m.text, s);
}
static struct msqid_ds now(void) { struct msqid_ds d; T(!msgctl(id, IPC_STAT, &d)); return d; }
static int ended(void) { int s; wait(&s); return s; }
static void rest(int ms) { nanosleep(&(struct timespec){ 0, ms * 1000000 }, NULL); }
static void came(int n) { (void)n; }
static sigjmp_buf out;
static void leave(int n) { (void)n; siglongjmp(out, 1); }
static void *get(void *p) { msgrcv(id, &m, sizeof m.text, 0, 0); return p; }
static void *put(void *p) { msgsnd(id, &m, 1, 0); return p; }
int main(int argc, char **argv) {
	struct msqid_ds d;
	pid_t p;
	pthread_t t;
	void *r;
	setvbuf(stdout, NULL, _IONBF, 0);
	if (argc > 1) {
		id = msgget(strtol(argv[1], NULL, 0), IPC_CREAT | 0640);
		if (argc > 2) return send(1, "abc", 0);
		return id == -1;
	}
	time_t from = time(NULL);
	FAILS(msgget(77, 0), ENOENT);
	T((id = msgget(77, IPC_CREAT | IPC_EXCL | 0640)) >= 0 && msgget(77, 0) == id);
	FAILS(msgget(77, IPC_CREAT | IPC_EXCL), EEXIST);
	int other = msgget(IPC_PRIVATE, 0600);
	T(other >= 0 && other != id && !msgctl(other, IPC_RMID, NULL));
	FAILS(msgctl(other, IPC_STAT, &d), EINVAL);
	FAILS(msgsnd(other, &(long){ 1 }, 0, 0), EINVAL);
	d = now();
	T(!d.msg_qnum && !d.msg_lspid && !d.msg_lrpid && !d.msg_stime && !d.msg_rtime && d.msg_ctime >= from && d.msg_qbytes == 16384 && d.msg_perm.mode == 0640 && d.msg_perm.uid == geteuid());

	// which one it gets
	FAILS(send(0, "a", 0), EINVAL);
	FAILS(send(-1, "a", 0), EINVAL);
	FAILS(msgsnd(id, &m, 16385, 0), EINVAL);
	T(!send(5, "five", 0) && !send(3, "three", 0) && !send(LONG_MAX, "", 0) && !send(3, "again", 0) && !send(4, "four", 0));
	d = now();
	T(d.msg_qnum == 5 && d.msg_lspid == getpid() && !d.msg_lrpid && d.msg_stime >= from && !d.msg_rtime);
	FAILS(msgrcv(id, &m, 100, 9, IPC_NOWAIT), ENOMSG);
	FAILS(msgrcv(id, &m, 100, -2, IPC_NOWAIT), ENOMSG);
	T(is(-4, 3, "three") && is(4, 4, "four") && is(-9, 3, "again") && is(0, 5, "five"));
	T(is(LONG_MIN, LONG_MAX, ""));
	FAILS(msgrcv(id, &m, 100, 0, IPC_NOWAIT), ENOMSG);
	d = now();
	T(!d.msg_qnum && d.msg_lrpid == getpid() && d.msg_rtime >= from);

	// one that's too long
	T(!send(1, "abcdef", 0));
	FAILS(msgrcv(id, &m, 3, 0, 0), E2BIG);
	memset(m.text, 0, 9);
	T(now().msg_qnum == 1 && msgrcv(id, &m, 3, 0, MSG_NOERROR) == 3 && !strcmp(m.text, "abc") && !now().msg_qnum);

	// a full queue
	m.type = 1;
	memset(m.text, 'x', sizeof m.text);
	T(!msgsnd(id, &m, 16384, 0));
	FAILS(msgsnd(id, &m, 1, IPC_NOWAIT), EAGAIN);
	if (!fork()) { m.type = 2; m.text[0] = 'y'; _exit(msgsnd(id, &m, 1, 0) || 0); }
	rest(20);
	T(now().msg_qnum == 1);
	m.text[16383] = 0;
	T(msgrcv(id, &m, sizeof m.text, 0, 0) == 16384 && m.text[16383] == 'x' && !ended() && is(0, 2, "y"));
	d.msg_qbytes = 4, d.msg_perm.mode = 0600;
	T(!msgctl(id, IPC_SET, &d) && now().msg_qbytes == 4 && now().msg_perm.mode == 0600 && !send(1, "abc", 0));
	FAILS(send(1, "de", IPC_NOWAIT), EAGAIN);
	if (!fork()) _exit(send(2, "de", 0) || 0);
	rest(20);
	d.msg_qbytes = 16384;
	T(!msgctl(id, IPC_SET, &d) && !ended() && is(0, 1, "abc") && is(0, 2, "de"));
	d.msg_qbytes = 16385;
	FAILS(msgctl(id, IPC_SET, &d), EINVAL);
	FAILS(msgctl(id, 99, &d), EINVAL);
	int n = 0;
	while (!send(1, "", IPC_NOWAIT)) n++;
	T(errno == EAGAIN && n == 1024);
	while (n && is(0, 1, "")) n--;
	T(!n);

	// signals
	sigaction(SIGUSR1, &(struct sigaction){ .sa_handler = came, .sa_flags = SA_RESTART }, NULL);
	signal(SIGUSR2, leave);
	p = getpid();
	if (!fork()) { rest(50); kill(p, SIGUSR1); _exit(0); }
	FAILS(msgrcv(id, &m, 100, 0, 0), EINTR);
	T(!ended());
	if (!fork()) { rest(50); kill(p, SIGUSR2); _exit(0); }
	if (!sigsetjmp(out, 1)) { msgrcv(id, &m, 100, 0, 0); T(0); }
	T(!ended() && !send(1, "a", 0) && is(0, 1, "a"));

	// both can be cancelled, before they wait & while they do, & take nothing then
	T(!pthread_create(&t, NULL, get, NULL));
	rest(20);
	T(!pthread_cancel(t) && !pthread_join(t, &r) && r == PTHREAD_CANCELED);
	m.type = 1;
	T(!msgsnd(id, &m, 16384, 0) && !pthread_create(&t, NULL, put, NULL));
	rest(20);
	T(!pthread_cancel(t) && !pthread_join(t, &r) && r == PTHREAD_CANCELED && now().msg_qnum == 1);
	pthread_create(&t, NULL, get, NULL);
	pthread_cancel(t);
	pthread_join(t, &r);
	if (now().msg_qnum) T(r == PTHREAD_CANCELED && msgrcv(id, &m, sizeof m.text, 0, 0) == 16384);

	// two talk, & each only takes what's for it
	if (!fork()) {
		for (int i = 0; i < ROUNDS; i++) if (msgrcv(id, &m, 100, 1, 0) != sizeof i || memcmp(m.text, &i, sizeof i) || (m.type = 2, msgsnd(id, &m, sizeof i, 0))) _exit(1);
		_exit(0);
	}
	for (int i = 0; i < ROUNDS; i++) {
		m.type = 1;
		memcpy(m.text, &i, sizeof i);
		T(!msgsnd(id, &m, sizeof i, 0) && msgrcv(id, &m, 100, 2, 0) == sizeof i && !memcmp(m.text, &i, sizeof i));
	}
	T(!ended());

	// many send at once, & none is lost
	for (int k = 0; k < 3; k++) if (!fork()) {
		memset(m.text, 'a' + k, 100);
		for (int i = 0; i < 300; i++) { m.type = i + 1; if (msgsnd(id, &m, 100, 0)) _exit(1); }
		_exit(0);
	}
	int next[3] = { 1, 1, 1 };
	for (int i = 0; i < 900; i++) {
		T(msgrcv(id, &m, 100, 0, 0) == 100);
		int k = m.text[99] - 'a';
		T(k >= 0 && k < 3 && m.text[0] == m.text[99] && m.type == next[k]++);
	}
	T(!ended() && !ended() && !ended() && !now().msg_qnum);

	// it goes while one waits
	if (!fork()) _exit(msgrcv(id, &m, 100, 0, 0) != -1 || errno != EIDRM);
	rest(50);
	T(!msgctl(id, IPC_RMID, NULL) && !ended());
	FAILS(msgrcv(id, &m, 100, 0, 0), EINVAL);
	FAILS(msgget(77, 0), ENOENT);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o t t.c
ok 0 'all right\n' ./t
ok 0 '' ./t 0x1234
ok 0 '' ./t 0x1234 x
filt='sed "1d; s/^q  *[0-9][0-9]*/q ID/; s/  *[0-9][0-9]*  *0  *[0-9]*:..:../ PID 0 TIME/; s/  *[0-9][0-9]*:..:..$/ TIME/"'
ok 0 'T         ID KEY        MODE        OWNER    GROUP   \nMessage Queues:\nq ID 0x1234     --rw-r----- root     root    \n' ipcs -q
ok 0 'T         ID KEY        MODE        OWNER    GROUP    CREATOR  CGROUP       CBYTES       QNUM     QBYTES      LSPID      LRPID    STIME    RTIME    CTIME\nMessage Queues:\nq ID 0x1234     --rw-r----- root     root     root     root              3          1      16384 PID 0 TIME no-entry TIME\n' ipcs -qa
filt=
bad 1 '' ipcrm -Q 0x1235
ok 0 '' ipcrm -Q 0x1234
bad 1 '' ipcrm -Q 0x1234
ok 0 '' ./t 9
ok 0 '' sh -c 'ipcrm -q $(ipcs -q | awk "/^q/{ print \$2 }")'
bad 1 '' ipcrm -Q 9
