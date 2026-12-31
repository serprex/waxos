# realtime signals: sigqueue, the order they come in, & their names
cat >t.c <<'X'
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static int n, got[99], from;
static void h(int s, siginfo_t *i, void *x) {
	if (i->si_code != SI_QUEUE && i->si_code != SI_TIMER) got[n++] = -1;
	got[n++] = (s - SIGRTMIN) * 100 + i->si_value.sival_int;
	from = i->si_pid;
}
static union sigval val(int v) { return (union sigval){ .sival_int = v }; }
static void *waits(void *x) {
	sigset_t m;
	siginfo_t i;
	sigemptyset(&m);
	sigaddset(&m, SIGRTMIN + 2);
	T(sigwaitinfo(&m, &i) == SIGRTMIN + 2 && i.si_code == SI_QUEUE && i.si_value.sival_int == 77 && i.si_pid == getppid());
	return NULL;
}
int main(int argc, char **argv) {
	struct sigaction a = { .sa_sigaction = h, .sa_flags = SA_SIGINFO };
	struct timespec no = {0};
	sigset_t all, none, was;
	siginfo_t i;
	int st, k;
	char b[SIG2STR_MAX];
	T(SIGRTMAX - SIGRTMIN + 1 >= RTSIG_MAX && SIGRTMAX < NSIG_MAX);
	sigfillset(&all);
	sigemptyset(&none);
	T(!sigaction(SIGRTMIN, &a, NULL) && !sigaction(SIGRTMIN + 1, &a, NULL) && !sigaction(SIGUSR1, &a, NULL));

	// it comes before sigqueue is done
	T(!sigqueue(getpid(), SIGRTMIN, val(5)) && n == 1 && got[0] == 5 && from == getpid());

	// from another process, to one that holds them, in the wrong order
	int to[2], back[2];
	char c;
	pipe(to);
	pipe(back);
	n = 0;
	pid_t p = fork();
	if (!p) {
		pthread_t t;
		sigprocmask(SIG_SETMASK, &all, NULL);
		pthread_create(&t, NULL, waits, NULL);
		write(back[1], "a", 1);
		read(to[0], &c, 1);
		pthread_join(t, NULL);
		sigpending(&was);
		T(sigismember(&was, SIGRTMIN) == 1 && sigismember(&was, SIGRTMIN + 1) == 1 && !sigismember(&was, SIGRTMAX) && !n);
		T(sigtimedwait(&all, &i, &no) == SIGUSR1 && i.si_value.sival_int == 1 && sigtimedwait(&all, &i, &no) == SIGUSR1 && i.si_value.sival_int == 2);
		T(sigtimedwait(&all, &i, &no) == SIGRTMIN && i.si_value.sival_int == 1);
		sigprocmask(SIG_SETMASK, &none, NULL);
		T(n == 3 && got[0] == 2 && got[1] == 3 && got[2] == 104 && from == getppid());
		return bad;
	}
	read(back[0], &c, 1);
	T(!sigqueue(p, SIGRTMIN + 1, val(4)));
	for (k = 1; k < 4; k++) T(!sigqueue(p, SIGRTMIN, val(k)));
	T(!sigqueue(p, SIGUSR1, val(1)) && !sigqueue(p, SIGUSR1, val(2)) && !sigqueue(p, SIGRTMIN + 2, val(77)));
	write(to[1], "a", 1);
	T(waitpid(p, &st, 0) == p && !st);

	// a full queue. A fork starts with none waiting, & exec keeps them
	sigprocmask(SIG_SETMASK, &all, &was);
	for (k = 0; k < SIGQUEUE_MAX; k++) T(!sigqueue(getpid(), SIGRTMIN, val(k)));
	T(sigqueue(getpid(), SIGRTMIN + 1, val(0)) == -1 && errno == EAGAIN);
	if (!(p = fork())) {
		T(!sigpending(&was) && was == 0 && !sigqueue(getpid(), SIGRTMAX, val(9)));
		if (bad) return 1;
		execl("./e", "e", NULL);
	}
	T(waitpid(p, &st, 0) == p && !st);
	n = 0;
	sigprocmask(SIG_SETMASK, &none, NULL);
	T(n == SIGQUEUE_MAX && got[0] == 0 && got[n - 1] == n - 1 && !sigqueue(getpid(), SIGRTMIN, val(0)));

	// what one process holds back doesn't count once that has ended
	if (!(p = fork())) { sigprocmask(SIG_SETMASK, &all, NULL); write(back[1], "a", 1); read(to[0], &c, 1); return 0; }
	read(back[0], &c, 1);
	for (k = 0; k < SIGQUEUE_MAX; k++) T(!sigqueue(p, SIGRTMIN, val(k)));
	T(sigqueue(p, SIGRTMIN, val(0)) == -1);
	write(to[1], "a", 1);
	waitpid(p, &st, 0);
	T(!sigqueue(getpid(), SIGRTMIN, val(0)));

	// two timers with the same signal both come, each once
	struct sigevent e = { .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGRTMIN };
	struct itimerspec at = { { 0, 1000000 }, { 0, 1000000 } };
	timer_t x, y;
	sigprocmask(SIG_SETMASK, &all, NULL);
	e.sigev_value.sival_int = 8;
	T(!timer_create(CLOCK_MONOTONIC, &e, &x));
	e.sigev_value.sival_int = 9;
	T(!timer_create(CLOCK_MONOTONIC, &e, &y) && !timer_settime(x, 0, &at, NULL) && !timer_settime(y, 0, &at, NULL));
	struct timespec ms = { 0, 30000000 };
	while (nanosleep(&ms, &ms)) ;
	at = (struct itimerspec){0};
	timer_settime(x, 0, &at, NULL);
	timer_settime(y, 0, &at, NULL);
	n = 0;
	sigprocmask(SIG_SETMASK, &none, NULL);
	T(n == 2 && got[0] + got[1] == 17 && got[0] != got[1] && timer_getoverrun(x) > 5 && timer_getoverrun(y) > 5);

	T(sigqueue(getpid(), SIGRTMAX + 1, val(0)) == -1 && errno == EINVAL && sigqueue(999999, SIGRTMIN, val(0)) == -1 && errno == ESRCH);
	T(!sigqueue(getpid(), 0, val(0)));
	for (k = SIGRTMIN; k <= SIGRTMAX; k++) T(!sig2str(k, b) && !str2sig(b, &st) && st == k);
	T(!sig2str(SIGRTMIN + 3, b) && !strcmp(b, "RTMIN+3") && !str2sig("RTMIN+6", &st) && st == SIGRTMAX - 1 && !str2sig("RTMAX-6", &st) && st == SIGRTMIN + 1);
	T(str2sig("RTMIN+7", &st) && str2sig("RTMAX-0", &st) && str2sig("RTMIN-1", &st) && !str2sig("39", &st) && st == SIGRTMAX && str2sig("40", &st));
	// none is done by default
	if (!(p = fork())) { raise(SIGRTMAX); return 0; }
	T(waitpid(p, &st, 0) == p && WIFSIGNALED(st) && WTERMSIG(st) == SIGRTMAX);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
cat >e.c <<'X'
#include <signal.h>
int main(void) {
	sigset_t m;
	siginfo_t i;
	sigemptyset(&m);
	sigaddset(&m, SIGRTMAX);
	return sigwaitinfo(&m, &i) != SIGRTMAX || i.si_value.sival_int != 9;
}
X
ok 0 '' c17 -o e e.c
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
