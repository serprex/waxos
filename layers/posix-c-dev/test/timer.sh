# alarm & timer_create
cat >t.c <<'X'
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
// waits for signals until e. pause could miss one that comes just after e was looked at
#define UNTIL(e) do { sigset_t all, was; sigfillset(&all); sigprocmask(SIG_BLOCK, &all, &was); while (!(e)) sigsuspend(&was); sigprocmask(SIG_SETMASK, &was, NULL); } while (0)
static volatile int got, many;
static siginfo_t last;
static void handler(int s) { got = s; }
static void info(int s, siginfo_t *i, void *u) { (void)u; got = s; many++; last = *i; }
static long ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000 + t.tv_nsec / 1000000; }
#define MS(n) { (n) / 1000, (n) % 1000 * 1000000 }
int main(int argc, char **argv) {
	if (argc > 1) {
		// alarm goes on after exec, timers don't
		if (*argv[1] == 'x') { pause(); return 9; }
		timer_t t;
		timer_create(CLOCK_MONOTONIC, &(struct sigevent){ .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGKILL - 1 }, &t);
		timer_settime(t, 0, &(struct itimerspec){ .it_value = MS(500) }, NULL);
		alarm(1);
		// a loop with no calls ends too
		if (*argv[1] == 'c') {
			alarm(0);
			timer_create(CLOCK_PROCESS_CPUTIME_ID, &(struct sigevent){ .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGKILL - 2 }, &t);
			timer_settime(t, 0, &(struct itimerspec){ .it_value = MS(100) }, NULL);
		}
		if (*argv[1] == 'l' || *argv[1] == 'c') for (volatile int i = 0;; i++) ;
		execl("./t", "t", "x", NULL);
	}
	T(!alarm(100) && alarm(5) == 100 && alarm(0) == 5 && !alarm(0));
	signal(SIGALRM, handler);
	long t0 = ms();
	alarm(1);
	T(sleep(5) >= 3 && got == SIGALRM && ms() - t0 >= 1000);
	struct sigaction a = { .sa_sigaction = info, .sa_flags = SA_SIGINFO };
	sigaction(SIGUSR1, &a, NULL);
	struct sigevent e = { .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGUSR1, .sigev_value.sival_int = 42 };
	timer_t t, u;
	struct itimerspec i = { .it_value = MS(50) }, o;
	T(!timer_create(CLOCK_MONOTONIC, &e, &t) && !timer_gettime(t, &o) && !o.it_value.tv_sec && !o.it_value.tv_nsec);
	t0 = ms();
	T(!timer_settime(t, 0, &i, NULL) && !timer_gettime(t, &o) && o.it_value.tv_nsec > 0 && o.it_value.tv_nsec <= 50000000 && !o.it_interval.tv_nsec);
	pause();
	T(got == SIGUSR1 && ms() - t0 >= 50 && last.si_code == SI_TIMER && last.si_value.sival_int == 42 && !timer_getoverrun(t) && !timer_gettime(t, &o) && !o.it_value.tv_nsec);
	// by CPU time, of which there's none while it waits
	timer_t c;
	struct timespec w = MS(200);
	T(!timer_create(CLOCK_PROCESS_CPUTIME_ID, &e, &c) && !timer_settime(c, 0, &(struct itimerspec){ .it_value = MS(100), .it_interval = MS(50) }, NULL));
	many = 0;
	T(!nanosleep(&w, NULL) && !many && !timer_gettime(c, &o) && o.it_value.tv_nsec > 50000000 && o.it_value.tv_nsec <= 100000000);
	clock_t c0 = clock();
	while (many < 3) for (volatile int k = 0; k < 100000; k++) if (!(k & 0xffff)) raise(SIGCONT);
	T(clock() - c0 >= 150000 && !timer_delete(c));
	T(!clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &w) && w.tv_sec * 1000 + w.tv_nsec / 1000000 >= 200 && w.tv_sec * 1000 + w.tv_nsec / 1000000 < ms());
	// so is a thread's
	struct timespec y;
	T(!clock_gettime(CLOCK_THREAD_CPUTIME_ID, &y));
	long cpu = y.tv_sec * 1000 + y.tv_nsec / 1000000;
	T(cpu >= 200 && cpu < ms() && !nanosleep(&(struct timespec)MS(200), NULL) && !clock_gettime(CLOCK_THREAD_CPUTIME_ID, &y) && y.tv_sec * 1000 + y.tv_nsec / 1000000 - cpu < 100);
	w.tv_sec += 60;
	T(!timer_create(CLOCK_PROCESS_CPUTIME_ID, &e, &c) && !timer_settime(c, TIMER_ABSTIME, &(struct itimerspec){ .it_value = w }, NULL) && !timer_gettime(c, &o) && o.it_value.tv_sec == 59 && !timer_delete(c));
	// again & again
	many = 0;
	i.it_interval = (struct timespec)MS(20);
	timer_settime(t, 0, &i, NULL);
	UNTIL(many >= 4);
	T(ms() - t0 >= 160);
	// one signal for those that went by while it was held
	sigset_t set;
	sigemptyset(&set);
	sigaddset(&set, SIGUSR1);
	sigprocmask(SIG_BLOCK, &set, NULL);
	nanosleep(&(struct timespec)MS(150), NULL);
	// it stops first, so no other comes meanwhile
	T(!timer_settime(t, 0, &(struct itimerspec){0}, &o) && o.it_interval.tv_nsec == 20000000);
	many = 0;
	sigprocmask(SIG_UNBLOCK, &set, NULL);
	T(many == 1 && timer_getoverrun(t) >= 4);
	sigprocmask(SIG_BLOCK, &set, NULL);
	siginfo_t si;
	i.it_interval.tv_nsec = 10000000;
	while (!sigtimedwait(&set, &si, &(struct timespec){0})) ;
	timer_settime(t, 0, &i, NULL);
	nanosleep(&(struct timespec)MS(300), NULL);
	T(sigwaitinfo(&set, &si) == SIGUSR1 && si.si_code == SI_TIMER && timer_getoverrun(t) >= 15);
	timer_settime(t, 0, &(struct itimerspec){0}, NULL);
	// one that nothing handles
	T(!timer_create(CLOCK_MONOTONIC, &(struct sigevent){ .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGCONT }, &u));
	sigset_t cont;
	sigemptyset(&cont);
	sigaddset(&cont, SIGCONT);
	sigprocmask(SIG_BLOCK, &cont, NULL);
	timer_settime(u, 0, &i, NULL);
	nanosleep(&(struct timespec)MS(300), NULL);
	T(!timer_settime(u, 0, &(struct itimerspec){0}, NULL) && !timer_getoverrun(u));
	sigprocmask(SIG_UNBLOCK, &cont, NULL);
	T(timer_getoverrun(u) >= 15 && !timer_delete(u));
	T(!timer_create(CLOCK_MONOTONIC, &(struct sigevent){ .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGCONT }, &u) && !timer_getoverrun(u) && !timer_delete(u));
	// at a time, past ones at once
	struct timespec now;
	T(!timer_create(CLOCK_REALTIME, NULL, &u) && u != t);
	clock_gettime(CLOCK_REALTIME, &now);
	i = (struct itimerspec){ .it_value = { now.tv_sec - 5, 0 } };
	got = 0;
	T(clock_nanosleep(99999, 0, &now, NULL) == EINVAL && clock_nanosleep(CLOCK_PROCESS_CPUTIME_ID, 0, &now, NULL) == ENOTSUP);
	T(!timer_settime(u, TIMER_ABSTIME, &i, NULL));
	UNTIL(got);
	T(got == SIGALRM);
	now.tv_nsec += 100000000;
	if (now.tv_nsec > 999999999) { now.tv_nsec -= 1000000000; now.tv_sec++; }
	i.it_value = now;
	got = 0;
	timer_settime(u, TIMER_ABSTIME, &i, NULL);
	UNTIL(got);
	clock_gettime(CLOCK_REALTIME, &i.it_value);
	T(i.it_value.tv_sec > now.tv_sec || (i.it_value.tv_sec == now.tv_sec && i.it_value.tv_nsec >= now.tv_nsec));
	T(!timer_delete(t) && timer_delete(t) == -1 && errno == EINVAL && timer_gettime(t, &o) == -1 && errno == EINVAL && timer_settime(99, 0, &i, NULL) == -1 && errno == EINVAL);
	i.it_value.tv_nsec = -1;
	T(timer_settime(u, 0, &i, NULL) == -1 && errno == EINVAL && timer_create(CLOCK_THREAD_CPUTIME_ID, NULL, &t) == -1 && errno == ENOTSUP && timer_create(77, NULL, &t) == -1 && errno == EINVAL);
	e.sigev_notify = 9;
	T(timer_create(CLOCK_MONOTONIC, &e, &t) == -1 && errno == EINVAL);
	int n = 0;
	while (!timer_create(CLOCK_MONOTONIC, &(struct sigevent){ .sigev_notify = SIGEV_NONE }, &t)) n++;
	T(n == sysconf(_SC_TIMER_MAX) - 1 && errno == EAGAIN);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
ok 142 '' ./t e
ok 136 '' ./t l
ok 135 '' ./t c
