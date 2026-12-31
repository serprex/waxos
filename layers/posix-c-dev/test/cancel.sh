# signals for each thread, cancel, pthread_atfork, SIGEV_THREAD, & a stack that's too deep
cat >start.h <<'X'
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <semaphore.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <wordexp.h>
static _Atomic int bad;
#define T(e) do if (!(e)) { dprintf(1, "line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static void nap(int n) { nanosleep(&(struct timespec){ n / 1000, n % 1000 * 1000000 }, NULL); }
// waits till e, but not for good
#define TILL(e) do { for (int i_ = 0; i_ < 5000 && !(e); i_++) nap(1); T(e); } while (0)
X

cat >sig.c <<'X'
#include "start.h"
static _Atomic int ready, got, stop;
static _Atomic(pthread_t) who;
static void on(int s) { who = pthread_self(); got++; }
static void *idle(void *x) {
	sigset_t m, old;
	sigemptyset(&m);
	sigaddset(&m, SIGUSR1);
	if (x) T(!pthread_sigmask(SIG_BLOCK, &m, &old) && !sigismember(&old, SIGUSR1));
	ready++;
	while (!stop) nap(1);
	pthread_sigmask(SIG_SETMASK, NULL, &old);
	T(sigismember(&old, SIGUSR1) == !!x);
	if (x) {
		// what came for it waited
		T(!sigpending(&old) && sigismember(&old, SIGUSR1));
		int n = got;
		T(!pthread_sigmask(SIG_UNBLOCK, &m, NULL) && got == n + 1 && who == pthread_self());
	}
	return NULL;
}
static void *waits(void *x) {
	sigset_t m;
	int s = 0;
	sigemptyset(&m);
	sigaddset(&m, SIGUSR2);
	ready++;
	T(!sigwait(&m, &s) && s == SIGUSR2);
	siginfo_t i;
	T(sigwaitinfo(&m, &i) == SIGUSR2 && i.si_pid == getpid() && i.si_code == SI_USER);
	T(sigtimedwait(&m, &i, &(struct timespec){ 0, 2000000 }) == -1 && errno == EAGAIN);
	ready++;
	return NULL;
}
static void *inherits(void *x) {
	sigset_t m;
	pthread_sigmask(SIG_BLOCK, NULL, &m);
	T(sigismember(&m, SIGHUP) && !sigismember(&m, SIGUSR1));
	return NULL;
}
// a handler that ends at the same time in many threads puts back the mask of its own
static _Atomic int many;
static void often(int s) { many++; }
static void *masks(void *x) {
	int own = (int)x ? SIGHUP : SIGTERM, other = (int)x ? SIGTERM : SIGHUP;
	sigset_t m;
	sigemptyset(&m);
	sigaddset(&m, own);
	pthread_sigmask(SIG_SETMASK, &m, NULL);
	for (int i = 0; i < 500; i++) {
		pthread_kill(pthread_self(), SIGWINCH);
		pthread_sigmask(SIG_SETMASK, NULL, &m);
		if (!sigismember(&m, own) || sigismember(&m, other) || sigismember(&m, SIGWINCH)) { T(!"mask"); break; }
	}
	return NULL;
}
int main(void) {
	pthread_t a, b;
	sigset_t m, old;
	struct sigaction act = { .sa_handler = on };
	T(!sigaction(SIGUSR1, &act, NULL));
	// one for the program goes to who doesn't hold it, & one for a thread only there
	sigemptyset(&m);
	T(!pthread_create(&a, NULL, idle, NULL) && !pthread_create(&b, NULL, idle, (void *)1));
	TILL(ready == 2);
	sigaddset(&m, SIGUSR1);
	pthread_sigmask(SIG_BLOCK, &m, &old);
	T(!kill(getpid(), SIGUSR1));
	TILL(got == 1);
	T(who == a);
	T(!pthread_kill(b, SIGUSR1));
	nap(5);
	T(got == 1 && !sigpending(&old) && !sigismember(&old, SIGUSR1));
	T(!pthread_kill(a, SIGUSR1));
	TILL(got == 2);
	T(who == a);
	T(!pthread_kill(pthread_self(), SIGUSR1) && got == 2 && !sigpending(&old) && sigismember(&old, SIGUSR1));
	T(!pthread_sigmask(SIG_UNBLOCK, &m, NULL) && got == 3 && who == pthread_self());
	stop = 1;
	T(!pthread_join(a, NULL) && !pthread_join(b, NULL) && got == 4);
	T(pthread_kill(pthread_self(), 99) == EINVAL && pthread_kill(pthread_self(), -1) == EINVAL && !pthread_kill(pthread_self(), 0));
	T(pthread_sigmask(9, &m, NULL) == EINVAL);

	// sigwait
	ready = 0;
	sigemptyset(&m);
	sigaddset(&m, SIGUSR2);
	pthread_sigmask(SIG_BLOCK, &m, NULL);
	T(!pthread_create(&a, NULL, waits, NULL));
	TILL(ready == 1);
	nap(2);
	T(!pthread_kill(a, SIGUSR2));
	nap(5);
	T(!kill(getpid(), SIGUSR2));
	TILL(ready == 2);
	T(!pthread_join(a, NULL));

	sigemptyset(&m);
	sigaddset(&m, SIGHUP);
	pthread_sigmask(SIG_SETMASK, &m, NULL);
	T(!pthread_create(&a, NULL, inherits, NULL));
	nap(5);
	T(!pthread_kill(a, 0) && !pthread_join(a, NULL));
	signal(SIGWINCH, often);
	pthread_t t[4];
	for (int i = 0; i < 4; i++) T(!pthread_create(&t[i], NULL, masks, (void *)(i & 1)));
	for (int i = 0; i < 4; i++) T(!pthread_join(t[i], NULL));
	T(many == 2000);

	// by default it's for the whole program, whichever thread it's sent to
	pid_t p = fork();
	int st;
	if (!p) {
		stop = 0;
		pthread_create(&a, NULL, idle, NULL);
		pthread_kill(a, SIGTERM);
		for (;;) nap(10);
	}
	T(waitpid(p, &st, 0) == p && WIFSIGNALED(st) && WTERMSIG(st) == SIGTERM);
	return bad;
}
X
ok 0 '' c17 -o sig sig.c
ok 0 '' ./sig

cat >cancel.c <<'X'
#include "start.h"
static _Atomic int in, cleaned, after, inits;
static pthread_mutex_t m;
static pthread_cond_t c = PTHREAD_COND_INITIALIZER;
static sem_t none;
static int p[2], s[2];
static pthread_t other;
static void clean(void *x) { cleaned++; }
static void given(void *x) { T(!pthread_mutex_unlock(&m)); cleaned++; }
static void *forever(void *x) { for (;;) pause(); }

#define F(name, call) static void *name(void *x) { char b[8]; struct pollfd f = { p[0], POLLIN }; fd_set r; sigset_t g; int n; \
	(void)b; (void)f; (void)r; (void)g; (void)n; sigemptyset(&g); FD_ZERO(&r); FD_SET(p[0], &r); struct timespec long_ = { 1000 }; (void)long_; \
	pthread_cleanup_push(clean, NULL); in++; call; after++; pthread_cleanup_pop(0); return NULL; }
F(f_read, read(p[0], b, 1))
F(f_sleep, sleep(1000))
F(f_nanosleep, nanosleep(&long_, NULL))
F(f_poll, poll(&f, 1, -1))
F(f_select, select(p[0] + 1, &r, NULL, NULL, NULL))
F(f_pselect, pselect(p[0] + 1, &r, NULL, NULL, NULL, &g))
F(f_pause, pause())
F(f_sigwait, sigwait((sigaddset(&g, SIGUSR2), &g), &n))
F(f_sem, sem_wait(&none))
F(f_join, pthread_join(other, NULL))
F(f_recv, recv(s[0], b, 1, 0))
F(f_wait, waitpid(-1, &n, 0))
F(f_open, open("fifo", O_RDONLY))
F(f_write, for (;;) write(p[1], b, 8))
F(f_test, for (;;) pthread_testcancel())
static void *f_cond(void *x) {
	pthread_mutex_lock(&m);
	pthread_cleanup_push(given, NULL);
	in++;
	for (;;) pthread_cond_wait(&c, &m);
	pthread_cleanup_pop(0);
}
static void ends(const char *name, void *(*f)(void *), int early) {
	pthread_t t;
	void *r = NULL;
	int was = cleaned;
	in = after = 0;
	T(!pthread_create(&t, NULL, f, NULL));
	if (!early) { TILL(in == 1); nap(2); }
	T(!pthread_cancel(t) && !pthread_join(t, &r));
	// early: it may not have begun, but then it ends at its first call
	if (r != PTHREAD_CANCELED || after || cleaned != was + 1) { dprintf(1, "%s: %d %d %d\n", name, r == PTHREAD_CANCELED, after, cleaned - was); bad = 1; }
}

static _Atomic int step;
static void *off(void *x) {
	int old;
	T(!pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, &old) && old == PTHREAD_CANCEL_ENABLE);
	step = 1;
	while (step == 1) nap(1);
	pthread_testcancel();
	nap(3);
	step = 3;
	T(!pthread_setcancelstate(PTHREAD_CANCEL_ENABLE, &old) && old == PTHREAD_CANCEL_DISABLE);
	step = 4;
	nap(1);
	step = 5;
	return NULL;
}
static void *async(void *x) {
	T(!pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, NULL));
	T(!pthread_cancel(pthread_self()) && !pthread_setcanceltype(PTHREAD_CANCEL_ASYNCHRONOUS, NULL));
	step = 6;
	pthread_setcancelstate(PTHREAD_CANCEL_ENABLE, NULL);
	step = 7;
	return NULL;
}
// one that's cancelled while it prints gives back the lock of the FILE first
static void *prints(void *x) { FILE *f = x; in++; for (;;) { fprintf(f, "%d\n", 12345); fflush(f); pthread_testcancel(); } }
static pthread_once_t once = PTHREAD_ONCE_INIT;
static void slow(void) { if (!inits++) { in++; nap(1000000); } }
static void *onces(void *x) { pthread_once(&once, slow); return NULL; }
static _Atomic int cleanups;
static void sleeps(void *x) { nap(2); cleanups++; }
static void *twice(void *x) {
	pthread_cleanup_push(sleeps, NULL);
	in++;
	pause();
	pthread_cleanup_pop(0);
	return NULL;
}
// what a function of libc's has is given back first
static void *expands(void *x) { wordexp_t w; in++; wordexp("$(cat fifo)", &w, 0); pthread_testcancel(); return NULL; }
int main(void) {
	pthread_t t, u;
	void *r;
	// one that sees who unlocks it
	pthread_mutexattr_t check;
	T(!pthread_mutexattr_init(&check) && !pthread_mutexattr_settype(&check, PTHREAD_MUTEX_ERRORCHECK) && !pthread_mutex_init(&m, &check));
	T(!pipe(p) && !socketpair(AF_UNIX, SOCK_STREAM, 0, s) && !mkfifo("fifo", 0600) && !sem_init(&none, 0, 0));
	T(!pthread_create(&other, NULL, forever, NULL));
	pid_t kid = fork();
	if (!kid) for (;;) pause();
	sigset_t g;
	sigemptyset(&g);
	sigaddset(&g, SIGUSR2);
	pthread_sigmask(SIG_BLOCK, &g, NULL);
#define E(f) ends(#f, f, 0)
	E(f_read); E(f_sleep); E(f_nanosleep); E(f_poll); E(f_select); E(f_pselect); E(f_pause); E(f_sigwait); E(f_sem); E(f_join);
	E(f_recv); E(f_wait); E(f_open); E(f_write); E(f_test); E(f_cond);
	T(!pthread_mutex_trylock(&m) && !pthread_mutex_unlock(&m));
	// it can come at any time
	for (int i = 0; i < 100; i++) {
		int was = cleaned;
		in = 0;
		T(!pthread_create(&t, NULL, i & 1 ? f_nanosleep : f_cond, NULL));
		while (!in) sched_yield();
		for (volatile int k = 0; k < i * 50; k++);
		T(!pthread_cancel(t) && !pthread_join(t, &r) && r == PTHREAD_CANCELED && cleaned == was + 1);
	}
	T(!kill(kid, SIGKILL) && waitpid(kid, NULL, 0) == kid);

	T(!pthread_create(&t, NULL, off, NULL));
	TILL(step == 1);
	T(!pthread_cancel(t));
	nap(3);
	T(step == 1);
	step = 2;
	T(!pthread_join(t, &r) && r == PTHREAD_CANCELED && step == 4);
	T(!pthread_create(&t, NULL, async, NULL) && !pthread_join(t, &r) && r == PTHREAD_CANCELED && step == 6);
	T(pthread_setcancelstate(7, NULL) == EINVAL && pthread_setcanceltype(7, NULL) == EINVAL);

	FILE *f = fopen("/dev/null", "w");
	for (int i = 0; i < 50; i++) {
		in = 0;
		T(!pthread_create(&t, NULL, prints, f));
		while (!in) sched_yield();
		T(!pthread_cancel(t) && !pthread_join(t, &r) && r == PTHREAD_CANCELED);
		T(!ftrylockfile(f));
		funlockfile(f);
	}

	int low = dup(0), fd;
	close(low);
	in = 0;
	T(!pthread_create(&t, NULL, expands, NULL));
	TILL(in == 1);
	nap(20);
	T(!pthread_cancel(t) && (fd = open("fifo", O_WRONLY)) >= 0 && !close(fd) && !pthread_join(t, &r) && r == PTHREAD_CANCELED);
	T((fd = dup(0)) == low && !close(fd) && waitpid(-1, NULL, 0) == -1 && errno == ECHILD);

	in = 0;
	T(!pthread_create(&t, NULL, onces, NULL));
	TILL(in == 1);
	T(!pthread_create(&u, NULL, onces, NULL));
	nap(3);
	T(!pthread_cancel(t) && !pthread_join(t, &r) && r == PTHREAD_CANCELED && !pthread_join(u, &r) && !r && inits == 2);

	// a second cancel doesn't stop the cleanup
	in = 0;
	T(!pthread_create(&t, NULL, twice, NULL));
	TILL(in == 1);
	T(!pthread_cancel(t) && !pthread_cancel(t) && !pthread_join(t, &r) && r == PTHREAD_CANCELED && cleanups == 1);
	T(!pthread_cancel(other) && !pthread_join(other, &r) && r == PTHREAD_CANCELED);
	exit(bad);
}
X
ok 0 '' c17 -o cancel cancel.c
ok 0 '' ./cancel

cat >fork.c <<'X'
#include "start.h"
static char b[16];
static int n;
#define F(f, c) static void f(void) { b[n++] = c; }
F(a1, 'a') F(a2, 'b') F(a3, 'c') F(b1, 'd') F(b2, 'e') F(b3, 'f')
static void on(int s) { }
static void *kick(void *x) { pthread_kill((pthread_t)x, SIGUSR1); return NULL; }
int main(void) {
	int st;
	T(!pthread_atfork(a1, a2, a3) && !pthread_atfork(b1, b2, b3) && !pthread_atfork(NULL, NULL, NULL));
	pid_t p = fork();
	if (!p) _exit(strcmp(b, "dacf"));
	T(!strcmp(b, "dabe") && waitpid(p, &st, 0) == p && !st);
	n = 0;
	memset(b, 0, sizeof b);
	if (!(p = _Fork())) _exit(*b);
	T(!*b && waitpid(p, &st, 0) == p && !st);
	// the child's threads know its new number
	signal(SIGUSR1, on);
	struct sigaction act = { .sa_handler = on };
	sigaction(SIGUSR1, &act, NULL);
	if (!(p = fork())) {
		pthread_t t;
		alarm(10);
		if (pthread_create(&t, NULL, kick, pthread_self())) _exit(2);
		_exit(pause() != -1 || errno != EINTR);
	}
	T(waitpid(p, &st, 0) == p && !st);
	return bad;
}
X
ok 0 '' c17 -o fork fork.c
ok 0 '' ./fork

cat >timer.c <<'X'
#include "start.h"
static _Atomic int n, sum;
static pthread_t mainly;
static void tick(union sigval v) {
	sigset_t m;
	T(!pthread_equal(pthread_self(), mainly) && !pthread_sigmask(0, NULL, &m) && sigismember(&m, SIGTERM));
	sum += v.sival_int;
	n++;
	// it may end like any other
	if (n == 2) pthread_exit(NULL);
}
int main(void) {
	timer_t t, u;
	pthread_attr_t a;
	pthread_attr_init(&a);
	pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
	pthread_attr_setstacksize(&a, 32768);
	mainly = pthread_self();
	struct sigevent e = { .sigev_notify = SIGEV_THREAD, .sigev_notify_function = tick, .sigev_value.sival_int = 3 };
	struct itimerspec s = { { 0, 2000000 }, { 0, 1000000 } }, was;
	T(!timer_create(CLOCK_MONOTONIC, &e, &t));
	e.sigev_notify_attributes = &a;
	e.sigev_value.sival_int = 1000;
	T(!timer_create(CLOCK_REALTIME, &e, &u) && t != u);
	T(!timer_gettime(t, &was) && !was.it_value.tv_sec && !was.it_value.tv_nsec);
	T(!timer_settime(t, 0, &s, NULL));
	TILL(n >= 5);
	T(timer_getoverrun(t) >= 0);
	T(!timer_settime(t, 0, &(struct itimerspec){ 0 }, &was) && was.it_interval.tv_nsec == 2000000 && was.it_value.tv_nsec <= 2000000 && was.it_value.tv_nsec > 0);
	nap(20);
	int k = n;
	T(sum == n * 3);
	nap(20);
	T(k == n);
	// once, at a time
	struct timespec now;
	clock_gettime(CLOCK_REALTIME, &now);
	T(!timer_settime(u, TIMER_ABSTIME, &(struct itimerspec){ .it_value = now }, NULL));
	TILL(sum == k * 3 + 1000);
	T(!timer_settime(t, 0, &(struct itimerspec){ .it_value.tv_sec = 100 }, NULL) && !timer_gettime(t, &was) && was.it_value.tv_sec >= 98);
	T(!timer_delete(t) && !timer_delete(u) && timer_delete(t) == -1 && errno == EINVAL);
	e.sigev_notify = 9;
	T(timer_create(CLOCK_MONOTONIC, &e, &t) == -1 && errno == EINVAL);
	// by CPU time
	e = (struct sigevent){ .sigev_notify = SIGEV_THREAD, .sigev_notify_function = tick };
	T(!timer_create(CLOCK_PROCESS_CPUTIME_ID, &e, &t) && !timer_settime(t, 0, &(struct itimerspec){ .it_value.tv_nsec = 100000000 }, NULL));
	k = n;
	nap(150);
	T(n == k);
	clock_t c = clock();
	while (n == k && clock() - c < 9000000) for (volatile int i = 0; i < 100000; i++) ;
	T(n == k + 1 && clock() - c >= 50000 && !timer_delete(t));
	// a timer alone doesn't keep the program
	T(!timer_create(CLOCK_MONOTONIC, &e, &t));
	if (bad) return 1;
	pthread_exit(NULL);
}
X
ok 0 '' c17 -o timer timer.c
ok 0 '' ./timer

# its stack ends where other memory starts, so the program ends
cat >deep.c <<'X'
#include "start.h"
static int deep(int n) { volatile char b[1024]; b[0] = n; return n ? deep(n - 1) + b[0] : (nap(1), 0); }
static void *run(void *x) { deep((int)x); return NULL; }
int main(int n, char **v) {
	pthread_t t;
	// what's below the stack is only this
	static char room[1 << 20];
	pthread_attr_t a;
	pthread_attr_init(&a);
	T(!pthread_attr_setstack(&a, (void *)(((int)room + (1 << 19) + 15) & -16), 65536));
	T(!pthread_create(&t, &a, run, (void *)(n > 1 ? 200 : 40)) && !pthread_join(t, NULL));
	dprintf(1, "ended\n");
	return bad;
}
X
ok 0 '' c17 -o deep deep.c
ok 0 'ended\n' ./deep
ok 0 '1\n' sh -c './deep x 2>&1 | grep -c "call stack exhausted"'
