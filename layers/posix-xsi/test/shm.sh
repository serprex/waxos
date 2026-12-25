# shmget, shmat, shmdt & shmctl, & what ipcs & ipcrm do with their segments
filt='sed 1d'
ok 0 'Shared Memory facility not in system.\n' ipcs -m
filt=
cat >t.c <<'X'
#include <errno.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/shm.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s, errno %d\n", __LINE__, #e, errno); bad = 1; } while (0)
#define FAILS(e, n) T((errno = 0, (e)) && errno == (n))
#define NONE(e, n) FAILS((e) == SHM_FAILED, n)
static int id;
static struct shmid_ds now(void) { struct shmid_ds d; T(!shmctl(id, IPC_STAT, &d)); return d; }
static int ended(void) { int s; wait(&s); return s; }
int main(int argc, char **argv) {
	struct shmid_ds d;
	char *p, *q;
	setvbuf(stdout, NULL, _IONBF, 0);
	if (argc > 2) { id = atoi(argv[2]); return now().shm_nattch; }
	if (argc > 1) return shmget(strtol(argv[1], NULL, 0), 1000, IPC_CREAT | 0640) == -1;
	time_t from = time(NULL);
	FAILS(shmget(77, 1, 0) == -1, ENOENT);
	FAILS(shmget(77, 0, IPC_CREAT) == -1, EINVAL);
	FAILS(shmget(77, (1u << 30) + 1, IPC_CREAT) == -1, EINVAL);
	T((id = shmget(77, 100000, IPC_CREAT | IPC_EXCL | 0640)) >= 0 && shmget(77, 0, 0) == id && shmget(77, 100000, IPC_CREAT) == id);
	FAILS(shmget(77, 1, IPC_CREAT | IPC_EXCL) == -1, EEXIST);
	FAILS(shmget(77, 100001, 0) == -1, EINVAL);
	FAILS(shmget(77, -1, 0) == -1, EINVAL);
	d = now();
	T(d.shm_segsz == 100000 && !d.shm_nattch && !d.shm_lpid && d.shm_cpid == getpid() && !d.shm_atime && !d.shm_dtime && d.shm_ctime >= from && d.shm_perm.mode == 0640);
	d.shm_perm.mode = 0600;
	T(!shmctl(id, IPC_SET, &d) && now().shm_perm.mode == 0600);
	FAILS(shmctl(id, 99, &d) == -1, EINVAL);
	FAILS(shmctl(id + 1, IPC_STAT, &d) == -1, EINVAL);
	NONE(shmat(id + 1, NULL, 0), EINVAL);
	FAILS(shmdt(NULL) == -1, EINVAL);
	FAILS(shmdt(&d) == -1, EINVAL);

	p = shmat(id, NULL, 0);
	if (p == SHM_FAILED && errno == ENOTSUP) {
		// without page tables no memory can be shared
		T(!now().shm_nattch && !shmctl(id, IPC_RMID, NULL));
		puts(bad ? "bad" : "no shared memory");
		return bad;
	}
	T(p != SHM_FAILED && !((uintptr_t)p % SHMLBA) && !p[0] && !p[99999]);
	d = now();
	T(d.shm_nattch == 1 && d.shm_lpid == getpid() && d.shm_atime >= from && !d.shm_dtime);

	// a second time, which can only be read
	q = shmat(id, NULL, SHM_RDONLY);
	T(q != SHM_FAILED && q != p && now().shm_nattch == 2);
	p[99999] = 7;
	T(q[99999] == 7);
	if (!fork()) { q[0] = 1; _exit(0); }
	T(WTERMSIG(ended()) == SIGSEGV);

	// a child has both too, from when fork is done till it ends
	for (int i = 0; i < 50; i++) {
		pid_t k = fork();
		if (!k) { p[1]++; pause(); _exit(0); }
		T(now().shm_nattch == 4);
		T(!kill(k, SIGKILL) && WTERMSIG(ended()) == SIGKILL && now().shm_nattch == 2);
	}
	if (!fork()) { T(!shmdt(p) && now().shm_nattch == 3 && !shmdt(q)); p = shmat(id, NULL, 0); p[2] = 9; _exit(0); }
	T(!ended() && p[2] == 9 && now().shm_nattch == 2);

	// where it's asked to be: not where one is
	NONE(shmat(id, p, 0), EINVAL);
	NONE(shmat(id, p + 1, 0), EINVAL);
	T(!shmdt(q) && now().shm_nattch == 1 && now().shm_dtime >= from);
	FAILS(shmdt(q) == -1, EINVAL);
	NONE(shmat(id, q + 1, 0), EINVAL);
	T(shmat(id, q + 5, SHM_RND) == q && q[2] == 9 && !shmdt(q) && shmat(id, q, 0) == q && !shmdt(q));
	NONE(shmat(id, &bad, SHM_RND), EINVAL);
	NONE(shmat(id, (void *)1, SHM_RND), EINVAL);

	// it stays when nobody has it
	T(!shmdt(p) && !now().shm_nattch && (p = shmat(id, NULL, 0)) != SHM_FAILED && p[2] == 9 && p[99999] == 7);

	// two add to the same number
	_Atomic int *n = (_Atomic int *)(p + 4);
	if (!fork()) { for (int i = 0; i < 100000; i++) atomic_fetch_add(n, 1); _exit(0); }
	for (int i = 0; i < 100000; i++) atomic_fetch_add(n, 1);
	T(!ended() && *n == 200000);

	// exec takes them away, but not one that fails
	if (!fork()) {
		char b[20];
		sprintf(b, "%d", id);
		T(execl("./none", "none", NULL) == -1 && errno == ENOENT && now().shm_nattch == 2);
		execl("./t", "t", "left", b, NULL);
		_exit(9);
	}
	T(WEXITSTATUS(ended()) == 1);

	// once removed it's only for who has it
	if (!fork()) { while (p[3] != 5) nanosleep(&(struct timespec){ 0, 1000000 }, NULL); p[3] = 6; _exit(0); }
	T(!shmctl(id, IPC_RMID, NULL));
	FAILS(shmget(77, 0, 0) == -1, ENOENT);
	FAILS(shmctl(id, IPC_STAT, &d) == -1, EINVAL);
	NONE(shmat(id, NULL, 0), EINVAL);
	p[3] = 5;
	T(!ended() && p[3] == 6);
	T(!system("ipcs -mo | awk '/^m/{ n++; if ($3 != \"0x0\" || $7 != 1) n = 9 } END { exit n != 1 }'"));
	T(!shmdt(p) && !system("ipcs -m | awk '/^m/{ n++ } END { exit n }'"));

	// the same if that one is killed
	T((id = shmget(77, 10, IPC_CREAT)) >= 0);
	int go[2];
	pipe(go);
	pid_t k = fork();
	if (!k) { shmat(id, NULL, 0); write(go[1], "", 1); pause(); _exit(0); }
	read(go[0], &d, 1);
	T(now().shm_nattch == 1 && !shmctl(id, IPC_RMID, NULL) && !system("ipcs -m | grep -q ^m"));
	T(!kill(k, SIGKILL) && WTERMSIG(ended()) == SIGKILL && system("ipcs -m | grep -q ^m"));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o t t.c
filt='sed "s/^no shared memory$/all right/"'
ok 0 'all right\n' ./t
ok 0 '' ./t 0x1234
filt='sed "1d; s/^m  *[0-9][0-9]*/m ID/; s/  *[0-9][0-9]*  *0 no-entry/ PID 0 no-entry/; s/  *[0-9][0-9]*:..:..$/ TIME/"'
ok 0 'T         ID KEY        MODE        OWNER    GROUP   \nShared Memory:\nm ID 0x1234     --rw-r----- root     root    \n' ipcs -m
ok 0 'T         ID KEY        MODE        OWNER    GROUP    CREATOR  CGROUP       NATTCH      SEGSZ       CPID       LPID    ATIME    DTIME    CTIME\nShared Memory:\nm ID 0x1234     --rw-r----- root     root     root     root              0       1000 PID 0 no-entry no-entry TIME\n' ipcs -ma
filt=
bad 1 '' ipcrm -M 0x1235
ok 0 '' ipcrm -M 0x1234
bad 1 '' ipcrm -M 0x1234
ok 0 '' ./t 9
ok 0 '' sh -c 'ipcrm -m $(ipcs -m | awk "/^m/{ print \$2 }")'
bad 1 '' ipcrm -M 9
