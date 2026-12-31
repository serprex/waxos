# <pthread.h>'s locks in memory that processes share. pthread.sh has those of threads
cat >t.c <<'X'
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
enum { N = 4, MANY = 5000, ROUNDS = 300, KILLS = 150 };
static int bad;
#define T(e) do if (!(e)) { dprintf(1, "line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static struct Shared {
	pthread_mutex_t plain, twice, check, robust, robust2;
	pthread_cond_t cond;
	pthread_rwlock_t rw;
	pthread_barrier_t bar;
	pthread_spinlock_t spin;
	int n[5], turn, a, b;
	_Atomic int ready, serial;
} *s;
static void nap(int ms) { nanosleep(&(struct timespec){ 0, ms * 1000000 }, NULL); }
static struct timespec in(int ms) {
	struct timespec t;
	clock_gettime(CLOCK_REALTIME, &t);
	t.tv_nsec += ms * 1000000;
	t.tv_sec += t.tv_nsec / 1000000000;
	t.tv_nsec %= 1000000000;
	return t;
}
static int ended(void) { int st; T(wait(&st) > 0); return st; }
static void kids(void (*f)(int)) {
	for (int i = 0; i < N; i++) if (!fork()) { f(i); _exit(bad); }
	for (int i = 0; i < N; i++) T(!ended());
}
static void count(int me) {
	for (int i = 0; i < MANY; i++) {
		T(!pthread_mutex_lock(&s->plain)); s->n[0]++; T(!pthread_mutex_unlock(&s->plain));
		T(!pthread_mutex_lock(&s->twice) && !pthread_mutex_lock(&s->twice)); s->n[1]++; T(!pthread_mutex_unlock(&s->twice) && !pthread_mutex_unlock(&s->twice));
		T(!pthread_mutex_lock(&s->check)); s->n[2]++; T(!pthread_mutex_unlock(&s->check));
		T(!pthread_mutex_lock(&s->robust)); s->n[3]++; T(!pthread_mutex_unlock(&s->robust));
		T(!pthread_spin_lock(&s->spin)); s->n[4]++; T(!pthread_spin_unlock(&s->spin));
	}
}
static void turns(int me) {
	pthread_mutex_t *m = &s->robust;
	for (int i = 0; i < ROUNDS; i++) {
		T(!pthread_mutex_lock(m));
		while (s->turn % N != me) T(!pthread_cond_wait(&s->cond, m));
		s->turn++;
		T(!pthread_cond_broadcast(&s->cond) && !pthread_mutex_unlock(m));
	}
}
static void meet(int me) {
	for (int i = 0; i < ROUNDS; i++) {
		s->ready++;
		int r = pthread_barrier_wait(&s->bar);
		T(!r || r == PTHREAD_BARRIER_SERIAL_THREAD);
		if (r) s->serial++;
		T(s->ready >= (i + 1) * N);
		pthread_barrier_wait(&s->bar);
	}
}
static void readwrite(int me) {
	for (int i = 0; i < MANY; i++) {
		int w = i % 8 == 0;
		T(!(w ? pthread_rwlock_wrlock : pthread_rwlock_rdlock)(&s->rw));
		if (w) { s->a++; s->b++; }
		else T(s->a == s->b);
		T(!pthread_rwlock_unlock(&s->rw));
	}
}
// what a process has isn't its child's
static void theirs(int me) {
	struct timespec t = in(20);
	T(pthread_mutex_unlock(&s->twice) == EPERM && pthread_mutex_unlock(&s->check) == EPERM && pthread_mutex_unlock(&s->robust) == EPERM);
	T(pthread_mutex_trylock(&s->twice) == EBUSY && pthread_mutex_trylock(&s->check) == EBUSY && pthread_mutex_trylock(&s->robust) == EBUSY);
	T(pthread_mutex_timedlock(&s->check, &t) == ETIMEDOUT && pthread_mutex_timedlock(&s->robust, &t) == ETIMEDOUT);
	T(pthread_mutex_consistent(&s->robust) == EINVAL);
}
// starts one that has the robust mutex, & waits till it does
static pid_t owner(int how) {
	s->ready = 0;
	pid_t p = fork();
	if (p) { while (!s->ready) nap(1); return p; }
	T(!pthread_mutex_lock(&s->robust) && !pthread_mutex_lock(&s->robust2));
	s->ready = 1;
	if (how == 0) _exit(0);
	if (how == 1) for (;;) pause();
	if (how == 2) for (volatile int i = 0; ; i++);
	nap(30);
	if (how == 3) _exit(0);
	execl("./t", "t", "nap", NULL);
	_exit(9);
}
static void died(pthread_mutex_t *m) { T(!pthread_mutex_consistent(m) && !pthread_mutex_unlock(m) && !pthread_mutex_lock(m) && !pthread_mutex_unlock(m)); }
// a and b are the same but for one that was killed in between
static void break_(int me) {
	for (;;) {
		int e = pthread_mutex_lock(&s->robust);
		if (e == EOWNERDEAD) { s->a = s->b; if (pthread_mutex_consistent(&s->robust)) _exit(1); }
		else if (e) _exit(2);
		if (s->a != s->b) _exit(3);
		s->b++;
		for (volatile int i = 0; i < 50; i++);
		s->a++;
		if (pthread_mutex_unlock(&s->robust)) _exit(4);
	}
}
static struct Shared *map(int fd) { return mmap(NULL, sizeof *s, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0); }
int main(int argc, char **argv) {
	pthread_mutexattr_t ma;
	pthread_condattr_t ca;
	pthread_rwlockattr_t ra;
	pthread_barrierattr_t ba;
	int n, st, fd;
	pid_t p, q[N];
	if (argc > 1 && !strcmp(argv[1], "nap")) { nap(200); return 0; }
	if (argc > 1) {
		// another program, which has the memory elsewhere
		T(mmap(NULL, 1 << 20, PROT_READ, MAP_SHARED | MAP_ANON, -1, 0) != MAP_FAILED);
		T((fd = shm_open("/t.pshared", O_RDWR, 0)) >= 0 && (s = map(fd)) != MAP_FAILED);
		T(pthread_mutex_trylock(&s->robust) == EBUSY && pthread_mutex_unlock(&s->check) == EPERM);
		T(!pthread_mutex_lock(&s->robust2));
		// it ends with that
		return bad;
	}
	T(!pthread_mutexattr_init(&ma) && !pthread_mutexattr_getpshared(&ma, &n) && n == PTHREAD_PROCESS_PRIVATE && pthread_mutexattr_setpshared(&ma, 2) == EINVAL);
	T(!pthread_condattr_init(&ca) && !pthread_condattr_getpshared(&ca, &n) && n == PTHREAD_PROCESS_PRIVATE && pthread_condattr_setpshared(&ca, 2) == EINVAL);
	T(!pthread_rwlockattr_init(&ra) && !pthread_rwlockattr_getpshared(&ra, &n) && n == PTHREAD_PROCESS_PRIVATE && pthread_rwlockattr_setpshared(&ra, 2) == EINVAL);
	T(!pthread_barrierattr_init(&ba) && !pthread_barrierattr_getpshared(&ba, &n) && n == PTHREAD_PROCESS_PRIVATE && pthread_barrierattr_setpshared(&ba, 2) == EINVAL);
	T(!pthread_mutexattr_setpshared(&ma, PTHREAD_PROCESS_SHARED) && !pthread_mutexattr_getpshared(&ma, &n) && n == PTHREAD_PROCESS_SHARED);
	T(!pthread_condattr_setpshared(&ca, PTHREAD_PROCESS_SHARED) && !pthread_condattr_getpshared(&ca, &n) && n == PTHREAD_PROCESS_SHARED);
	T(!pthread_rwlockattr_setpshared(&ra, PTHREAD_PROCESS_SHARED) && !pthread_rwlockattr_getpshared(&ra, &n) && n == PTHREAD_PROCESS_SHARED);
	T(!pthread_barrierattr_setpshared(&ba, PTHREAD_PROCESS_SHARED) && !pthread_barrierattr_getpshared(&ba, &n) && n == PTHREAD_PROCESS_SHARED);

	shm_unlink("/t.pshared");
	T((fd = shm_open("/t.pshared", O_RDWR | O_CREAT | O_EXCL, 0600)) >= 0 && !ftruncate(fd, sizeof *s) && (s = map(fd)) != MAP_FAILED);
	T(!pthread_mutex_init(&s->plain, &ma) && !pthread_cond_init(&s->cond, &ca) && !pthread_rwlock_init(&s->rw, &ra) && !pthread_barrier_init(&s->bar, &ba, N));
	T(!pthread_spin_init(&s->spin, PTHREAD_PROCESS_SHARED) && pthread_spin_init(&s->spin, 2) == EINVAL);
	T(!pthread_mutexattr_settype(&ma, PTHREAD_MUTEX_RECURSIVE) && !pthread_mutex_init(&s->twice, &ma));
	T(!pthread_mutexattr_settype(&ma, PTHREAD_MUTEX_ERRORCHECK) && !pthread_mutex_init(&s->check, &ma));
	T(!pthread_mutexattr_setrobust(&ma, PTHREAD_MUTEX_ROBUST) && !pthread_mutex_init(&s->robust, &ma) && !pthread_mutex_init(&s->robust2, &ma));

	kids(count);
	for (int i = 0; i < 5; i++) T(s->n[i] == N * MANY);
	kids(turns);
	T(s->turn == N * ROUNDS);
	kids(meet);
	T(s->serial == ROUNDS);
	kids(readwrite);
	T(s->a == N * (MANY / 8) && s->a == s->b);

	T(!pthread_mutex_lock(&s->twice) && !pthread_mutex_lock(&s->check) && !pthread_mutex_lock(&s->robust));
	T(pthread_mutex_lock(&s->check) == EDEADLK && pthread_mutex_lock(&s->robust) == EDEADLK);
	kids(theirs);
	if (!fork()) { execl("./t", "t", "x", NULL); _exit(9); }
	T(!ended() && pthread_mutex_lock(&s->robust2) == EOWNERDEAD);
	died(&s->robust2);
	T(!pthread_mutex_unlock(&s->twice) && !pthread_mutex_unlock(&s->check) && !pthread_mutex_unlock(&s->robust));

	// who has it is gone already, waits, runs, ends while we wait, & runs another program
	for (int how = 0; how < 5; how++) {
		p = owner(how);
		if (how == 0) T(!ended() && pthread_mutex_trylock(&s->robust) == EOWNERDEAD);
		else {
			T(pthread_mutex_trylock(&s->robust) == EBUSY);
			if (how < 3) T(!kill(p, SIGKILL));
			T(pthread_mutex_lock(&s->robust) == EOWNERDEAD);
			st = ended();
			T(how < 3 ? WIFSIGNALED(st) : !st);
		}
		died(&s->robust);
		T(pthread_mutex_lock(&s->robust2) == EOWNERDEAD);
		died(&s->robust2);
	}

	// killed at any moment
	s->a = s->b = 0;
	for (int i = 0; i < N; i++) if (!(q[i] = fork())) break_(i);
	for (int i = 0; i < KILLS; i++) {
		nap(i % 3 + 1);
		int k = i % N;
		T(!kill(q[k], SIGKILL) && waitpid(q[k], &st, 0) == q[k] && WIFSIGNALED(st) && WTERMSIG(st) == SIGKILL);
		if (!(q[k] = fork())) break_(k);
	}
	// they still get it
	for (int i = 0; i < 5; i++) {
		struct timespec t = in(900);
		n = pthread_mutex_timedlock(&s->robust, &t);
		T(!n || n == EOWNERDEAD);
		if (n) { s->a = s->b; T(!pthread_mutex_consistent(&s->robust)); }
		T(s->a == s->b && s->a > i);
		T(!pthread_mutex_unlock(&s->robust));
		nap(1);
	}
	for (int i = 0; i < N; i++) { kill(q[i], SIGKILL); T(waitpid(q[i], &st, 0) == q[i] && WIFSIGNALED(st)); }
	n = pthread_mutex_lock(&s->robust);
	T(!n || n == EOWNERDEAD);
	if (n) pthread_mutex_consistent(&s->robust);
	T(!pthread_mutex_unlock(&s->robust));

	// nobody made it right again
	owner(0);
	T(!ended() && pthread_mutex_lock(&s->robust) == EOWNERDEAD && !pthread_mutex_unlock(&s->robust) && pthread_mutex_lock(&s->robust) == ENOTRECOVERABLE);
	T(!pthread_mutex_destroy(&s->robust) && !pthread_cond_destroy(&s->cond) && !pthread_barrier_destroy(&s->bar) && !pthread_rwlock_destroy(&s->rw));
	T(!shm_unlink("/t.pshared"));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
