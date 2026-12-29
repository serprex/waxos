# semaphores that processes share: sem_open, sem_close, sem_unlink, & sem_init with pshared. pthread.sh has those of threads
cat >t.c <<'X'
#include <errno.h>
#include <limits.h>
#include <semaphore.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s, errno %d\n", __LINE__, #e, errno); bad = 1; } while (0)
#define FAILS(e, n) T((errno = 0, (e)) && errno == (n))
#define ROUNDS 2000
static int val(sem_t *s) { int n; sem_getvalue(s, &n); return n; }
static int ended(void) { int s; wait(&s); return s; }
static void came(int n) { (void)n; }
int main(int argc, char **argv) {
	sem_t *a, *b, *c;
	int i;
	char name[NAME_MAX + 9];
	setvbuf(stdout, NULL, _IONBF, 0);
	if (argc > 1) {
		// a program that only knows the name
		T((a = sem_open("/t.a", 0)) != SEM_FAILED && (b = sem_open("/t.b", O_CREAT, 0600, 7)) != SEM_FAILED);
		for (i = 0; i < ROUNDS; i++) { T(!sem_wait(a)); T(!sem_post(b)); }
		return bad;
	}
	if (mmap(NULL, 1, PROT_READ, MAP_SHARED | MAP_ANON, -1, 0) == MAP_FAILED) {
		// not without page tables
		FAILS(sem_open("/t.a", O_CREAT, 0600, 0) == SEM_FAILED, ENOTSUP);
		puts(bad ? "bad" : "all right");
		return bad;
	}
	sem_unlink("/t.a");
	sem_unlink("/t.b");
	FAILS(sem_open("/t.a", 0) == SEM_FAILED, ENOENT);
	FAILS(sem_open("/t.a", O_CREAT, 0600, SEM_VALUE_MAX + 1u) == SEM_FAILED, EINVAL);
	FAILS(sem_open("/", O_CREAT, 0600, 1) == SEM_FAILED, EINVAL);
	memset(name, 'n', sizeof name);
	name[0] = '/', name[NAME_MAX + 8] = 0;
	FAILS(sem_open(name, O_CREAT, 0600, 1) == SEM_FAILED, ENAMETOOLONG);
	T((a = sem_open("/t.a", O_CREAT | O_EXCL, 0600, 3)) != SEM_FAILED && val(a) == 3);
	FAILS(sem_open("/t.a", O_CREAT | O_EXCL, 0600, 3) == SEM_FAILED, EEXIST);
	T((b = sem_open("/t.a", O_CREAT, 0600, 9)) == a && val(b) == 3 && !sem_wait(b) && val(a) == 2 && !sem_close(b));
	T(!sem_wait(a) && !sem_wait(a) && sem_trywait(a) == -1 && errno == EAGAIN);

	// two programs take turns
	T((b = sem_open("/t.b", O_CREAT, 0600, 0)) != SEM_FAILED);
	if (!fork()) { execl("./t", "t", "x", NULL); _exit(9); }
	for (i = 0; i < ROUNDS; i++) { T(!sem_post(a)); T(!sem_wait(b)); }
	T(!ended() && !val(a) && !val(b));

	// a time, & a signal
	struct timespec t;
	clock_gettime(CLOCK_REALTIME, &t);
	T(sem_timedwait(a, &t) == -1 && errno == ETIMEDOUT);
	sigaction(SIGUSR1, &(struct sigaction){ .sa_handler = came }, NULL);
	pid_t p = getpid();
	if (!fork()) { nanosleep(&(struct timespec){ 0, 50000000 }, NULL); kill(p, SIGUSR1); _exit(0); }
	FAILS(sem_wait(a) == -1, EINTR);
	T(!ended());

	// one that has no name any more is still there, & the next with that name is another
	T(!sem_unlink("/t.a") && !sem_post(a) && val(a) == 1);
	FAILS(sem_unlink("/t.a") == -1, ENOENT);
	T((c = sem_open("/t.a", O_CREAT, 0600, 0)) != SEM_FAILED && c != a && !val(c) && val(a) == 1);
	T(!sem_close(a) && !sem_close(b) && !sem_close(c) && !sem_unlink("/t.a") && !sem_unlink("/t.b"));
	FAILS(sem_close(a) == -1, EINVAL);

	// with no name, in memory a child has too
	T((a = mmap(NULL, sizeof *a * 2, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0)) != MAP_FAILED);
	T(!sem_init(a, 1, 0) && !sem_init(a + 1, 1, 0));
	for (int k = 0; k < 4; k++) if (!fork()) {
		for (i = 0; i < ROUNDS / 4; i++) sem_wait(a), sem_post(a + 1);
		_exit(0);
	}
	for (i = 0; i < ROUNDS; i++) sem_post(a);
	for (i = 0; i < ROUNDS; i++) sem_wait(a + 1);
	for (i = 0; i < 4; i++) T(!ended());
	T(!val(a) && !val(a + 1));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
