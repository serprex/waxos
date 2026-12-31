# msg.sh & shm.sh run meanwhile, so nothing here is about what queues & segments there are
filt='sed "1s/as of ... ... .. ..:..:.. .* ....$/as of DATE/"'
ok 0 'IPC status from waxos as of DATE\nSemaphore facility not in system.\n' ipcs -s
filt='awk "/^(Message|Shared|Semaphore)/{ print substr(\$1, 1, 6) }"'
ok 0 'Messag\nShared\nSemaph\n' ipcs
ok 0 'Messag\nSemaph\n' ipcs -sqa
ok 0 'Shared\n' ipcs -m -bcopt
filt=
bad 2 '' ipcs -z
bad 2 '' ipcs x
ok 0 '' ipcrm
bad 1 '' ipcrm -q 9999
bad 1 '' ipcrm -M 0x12 -s 9999
bad 2 '' ipcrm -q
bad 2 '' ipcrm x

# semget, semop & semctl, & what ipcs & ipcrm do with their sets
cat >t.c <<'X'
#include <errno.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/sem.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s, errno %d\n", __LINE__, #e, errno); bad = 1; } while (0)
#define FAILS(e, n) T((errno = 0, (e)) == -1 && errno == (n))
#define OPS(...) semop(id, (struct sembuf[]){ __VA_ARGS__ }, sizeof (struct sembuf[]){ __VA_ARGS__ } / sizeof(struct sembuf))
#define ROUNDS 2000
union semun { int val; struct semid_ds *buf; unsigned short *array; };
static int id;
static int get(int i, int cmd) { return semctl(id, i, cmd); }
static int set(int i, int v) { return semctl(id, i, SETVAL, (union semun){ .val = v }); }
static int ended(void) { int s; wait(&s); return s; }
static void rest(void) { nanosleep(&(struct timespec){ 0, 2000000 }, NULL); }
static void came(int n) { (void)n; }
static sigjmp_buf out;
static void leave(int n) { (void)n; siglongjmp(out, 1); }
int main(int argc, char **argv) {
	struct semid_ds d;
	unsigned short v[3] = { 4, 5, 6 };
	setvbuf(stdout, NULL, _IONBF, 0);
	if (argc > 2) { id = atoi(argv[2]); return get(0, GETVAL); }
	if (argc > 1) return semget(strtol(argv[1], NULL, 0), 2, IPC_CREAT | 0640) == -1;
	time_t from = time(NULL);

	FAILS(semget(77, 1, 0), ENOENT);
	FAILS(semget(77, 0, IPC_CREAT), EINVAL);
	FAILS(semget(77, 257, IPC_CREAT), EINVAL);
	T((id = semget(77, 3, IPC_CREAT | IPC_EXCL | 0640)) >= 0);
	FAILS(semget(77, 3, IPC_CREAT | IPC_EXCL), EEXIST);
	FAILS(semget(77, 4, 0), EINVAL);
	T(semget(77, 0, 0) == id && semget(77, 2, IPC_CREAT) == id);
	int other = semget(IPC_PRIVATE, 1, 0600), third = semget(IPC_PRIVATE, 1, 0600);
	T(other >= 0 && third >= 0 && other != third && other != id);
	T(!semctl(other, 0, IPC_RMID) && !semctl(third, 0, IPC_RMID));
	FAILS(semctl(other, 0, GETVAL), EINVAL);
	T(!semctl(id, 0, IPC_STAT, (union semun){ .buf = &d }) && d.sem_nsems == 3 && (d.sem_perm.mode & 0777) == 0640 && !d.sem_otime && d.sem_ctime >= from && d.sem_perm.uid == geteuid() && d.sem_perm.cgid == getegid());
	T(!get(0, GETVAL) && !get(0, GETPID) && !get(2, GETNCNT) && !get(2, GETZCNT));

	T(!semctl(id, 0, SETALL, (union semun){ .array = v }) && get(2, GETVAL) == 6 && !set(1, 9));
	v[0] = v[1] = v[2] = 0;
	T(!semctl(id, 0, GETALL, (union semun){ .array = v }) && v[0] == 4 && v[1] == 9 && v[2] == 6);
	FAILS(set(1, 32768), ERANGE);
	FAILS(set(1, -1), ERANGE);
	FAILS(set(3, 1), EINVAL);
	FAILS(get(-1, GETVAL), EINVAL);
	FAILS(semctl(id, 0, 99), EINVAL);
	d.sem_perm.mode = 0600;
	T(!semctl(id, 0, IPC_SET, (union semun){ .buf = &d }) && !semctl(id, 0, IPC_STAT, (union semun){ .buf = &d }) && (d.sem_perm.mode & 0777) == 0600);

	// all of them, in order, or none
	FAILS(OPS({ 0, -1, 0 }, { 1, -10, IPC_NOWAIT }), EAGAIN);
	T(get(0, GETVAL) == 4 && !get(0, GETPID));
	FAILS(OPS({ 0, 0, IPC_NOWAIT }), EAGAIN);
	FAILS(OPS({ 0, 1, 0 }, { 3, 1, 0 }), EFBIG);
	FAILS(OPS({ 0, 32767, 0 }), ERANGE);
	FAILS(semop(id, NULL, 257), E2BIG);
	T(!OPS({ 0, -4, 0 }, { 0, 0, 0 }, { 0, 2, 0 }, { 0, -1, 0 }) && get(0, GETVAL) == 1 && get(0, GETPID) == getpid());
	T(!semctl(id, 0, IPC_STAT, (union semun){ .buf = &d }) && d.sem_otime >= from);

	// one waits for more, & one for 0
	T(!set(0, 0) && !set(1, 1));
	if (!fork()) _exit(OPS({ 0, -2, 0 }) || 0);
	if (!fork()) _exit(OPS({ 1, 0, 0 }) || 0);
	while (get(0, GETNCNT) != 1 || get(1, GETZCNT) != 1) rest();
	T(!get(0, GETZCNT) && !get(1, GETNCNT) && !OPS({ 0, 1, 0 }));
	rest();
	T(get(0, GETNCNT) == 1 && get(0, GETVAL) == 1 && !OPS({ 0, 1, 0 }, { 1, -1, 0 }) && !ended() && !ended());
	T(!get(0, GETVAL) && !get(0, GETNCNT) && !get(1, GETZCNT));

	// a signal
	sigaction(SIGUSR1, &(struct sigaction){ .sa_handler = came }, NULL);
	pid_t p = getpid();
	if (!fork()) { while (!get(0, GETNCNT)) rest(); kill(p, SIGUSR1); _exit(0); }
	FAILS(OPS({ 0, -1, 0 }), EINTR);
	T(!ended() && !get(0, GETNCNT));

	// what a process did is undone when it ends, however it does, but not once the value was set
	T(!set(0, 5) && !set(1, 5) && !set(2, 0));
	if (!fork()) {
		T(!OPS({ 0, -3, SEM_UNDO }, { 1, 2, SEM_UNDO }, { 2, 1, 0 }) && !OPS({ 0, -1, SEM_UNDO }) && get(0, GETVAL) == 1);
		// a child undoes nothing of its parent's
		if (!fork()) _exit(0);
		T(!ended() && get(0, GETVAL) == 1);
		raise(SIGKILL);
	}
	T(WTERMSIG(ended()) == SIGKILL && get(0, GETVAL) == 5 && get(1, GETVAL) == 5 && get(2, GETVAL) == 1);
	if (!fork()) _exit(OPS({ 0, -3, SEM_UNDO }, { 1, -3, SEM_UNDO }) || set(0, 8));
	T(!ended() && get(0, GETVAL) == 8 && get(1, GETVAL) == 5);

	// one that waits hears of that too, & one that's killed no longer counts
	T(!set(0, 1));
	if (!(p = fork())) { OPS({ 0, -1, SEM_UNDO }); pause(); _exit(0); }
	while (get(0, GETVAL)) rest();
	if (!fork()) _exit(OPS({ 0, -1, 0 }) || 0);
	pid_t q = fork();
	if (!q) _exit(OPS({ 0, -9, 0 }) || 0);
	while (get(0, GETNCNT) != 2) rest();
	T(!kill(q, SIGKILL) && waitpid(q, NULL, 0) == q && get(0, GETNCNT) == 1);
	T(!kill(p, SIGKILL) && waitpid(p, NULL, 0) == p && !ended() && !get(0, GETVAL));

	// another program in the same process still has to undo it
	T(!set(0, 1));
	if (!fork()) {
		char b[20];
		snprintf(b, sizeof b, "%d", id);
		T(!OPS({ 0, -1, SEM_UNDO }));
		execl("./t", "t", "left", b, NULL);
		_exit(9);
	}
	T(!ended() && get(0, GETVAL) == 1);

	// a handler that doesn't come back leaves nothing locked
	T(!set(0, 0));
	signal(SIGUSR2, leave);
	p = getpid();
	if (!fork()) { while (!get(0, GETNCNT)) rest(); kill(p, SIGUSR2); _exit(0); }
	if (!sigsetjmp(out, 1)) { OPS({ 0, -1, 0 }); T(0); }
	T(!get(0, GETNCNT));
	T(!ended() && !set(0, 1) && !OPS({ 0, -1, 0 }));

	// two take turns
	T(!set(0, 0) && !set(1, 0));
	if (!fork()) { for (int i = 0; i < ROUNDS; i++) if (OPS({ 0, -1, 0 }) || OPS({ 1, 1, 0 })) _exit(1); _exit(0); }
	for (int i = 0; i < ROUNDS; i++) T(!OPS({ 0, 1, 0 }) && !OPS({ 1, -1, 0 }));
	T(!ended());

	// it goes while one waits
	if (!fork()) _exit(OPS({ 0, -1, 0 }) != -1 || errno != EIDRM);
	while (!get(0, GETNCNT)) rest();
	T(!semctl(id, 0, IPC_RMID) && !ended());
	FAILS(OPS({ 0, 1, 0 }), EINVAL);
	FAILS(semget(77, 0, 0), ENOENT);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o t t.c
ok 0 'all right\n' ./t
ok 0 '' ./t 0x1234
filt='sed "1d; s/^s  *[0-9][0-9]*/s ID/; s/  *[0-9][0-9]*:..:..$/ TIME/"'
ok 0 'T         ID KEY        MODE        OWNER    GROUP   \nSemaphores:\ns ID 0x1234     --ra-r----- root     root    \n' ipcs -s
ok 0 'T         ID KEY        MODE        OWNER    GROUP    CREATOR  CGROUP        NSEMS    OTIME    CTIME\nSemaphores:\ns ID 0x1234     --ra-r----- root     root     root     root              2 no-entry TIME\n' ipcs -sa
filt=
bad 1 '' ipcrm -S 0x1235
ok 0 '' ipcrm -S 0x1234
bad 1 '' ipcrm -S 0x1234
ok 0 '' ./t 9
ok 0 '' sh -c 'ipcrm -s $(ipcs -s | awk "/^s/{ print \$2 }")'
bad 1 '' ipcrm -S 9
