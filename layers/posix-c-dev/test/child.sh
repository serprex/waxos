# SIGCHLD, how a program ended, who sent a signal, the mask & groups of those we start, & sessions
cat >t.c <<'X'
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
// waits for signals until e. pause could miss one that comes just after e was looked at
#define UNTIL(e) do { sigset_t all, was; sigfillset(&all); sigprocmask(SIG_BLOCK, &all, &was); while (!(e)) sigsuspend(&was); sigprocmask(SIG_SETMASK, &was, NULL); } while (0)
extern char **environ;
static volatile int many;
static siginfo_t last;
static void info(int s, siginfo_t *i, void *u) { (void)s; (void)u; many++; last = *i; }
static void usr1(int s) { (void)s; many++; }
static pid_t run(const posix_spawnattr_t *at, char *a, char *b, char *c) {
	pid_t p = 0;
	T(!posix_spawnp(&p, a, NULL, at, (char *[]){ a, b, c, NULL }, environ));
	return p;
}
static pid_t sh(char *cmd) { return run(NULL, "sh", "-c", cmd); }

int main(int argc, char **argv) {
	int st;
	sigset_t set, none, old;
	siginfo_t i;
	sigemptyset(&none);
	if (argc > 1 && *argv[1] == 'm') {
		// the mask it was started with, & one that's waiting
		sigprocmask(SIG_BLOCK, NULL, &old);
		sigpending(&set);
		printf("%d%d%d %d\n", sigismember(&old, SIGTERM), sigismember(&old, SIGUSR1), sigismember(&old, SIGINT), sigismember(&set, SIGTERM));
		return 0;
	}
	if (argc > 1 && *argv[1] == 'o') {
		posix_spawnattr_t at;
		posix_spawnattr_init(&at);
		posix_spawnattr_setflags(&at, POSIX_SPAWN_SETPGROUP);
		pid_t p = run(&at, "sh", "-c", "trap 'echo >hup; exit' HUP; kill -STOP $$; sleep 9");
		return waitpid(p, &st, WUNTRACED) != p || !WIFSTOPPED(st);
	}
	if (argc > 1) {
		// one that uses no signals ends as soon as they're let through, not before
		puts("held");
		return 0;
	}

	// no race: it's held until sigsuspend
	sigemptyset(&set);
	sigaddset(&set, SIGCHLD);
	sigprocmask(SIG_BLOCK, &set, NULL);
	struct sigaction a = { .sa_sigaction = info, .sa_flags = SA_SIGINFO | SA_RESTART };
	sigaction(SIGCHLD, &a, NULL);
	pid_t p = sh("exit 7");
	T(sigsuspend(&none) == -1 && many == 1 && last.si_signo == SIGCHLD && last.si_code == CLD_EXITED && last.si_pid == p && last.si_status == 7);
	T(waitpid(p, &st, WNOHANG) == p && WIFEXITED(st) && WEXITSTATUS(st) == 7);
	// a wait gives the program first
	sigprocmask(SIG_SETMASK, &none, NULL);
	p = sh("exit 0");
	T(waitpid(p, &st, 0) == p && !st);
	UNTIL(many >= 2);
	// by a signal, & by a status that looks like one
	p = run(NULL, "sleep", "9", NULL);
	kill(p, SIGTERM);
	T(waitpid(p, &st, 0) == p && WIFSIGNALED(st) && WTERMSIG(st) == SIGTERM && !WIFEXITED(st) && !WIFSTOPPED(st) && !WCOREDUMP(st));
	UNTIL(many >= 3);
	T(last.si_code == CLD_KILLED && last.si_status == SIGTERM && last.si_pid == p);
	p = sh("exit 143");
	T(!waitid(P_PID, p, &i, WEXITED) && i.si_code == CLD_EXITED && i.si_status == 143);
	T((st = system("kill -HUP $$")) != -1 && WIFSIGNALED(st) && WTERMSIG(st) == SIGHUP);
	UNTIL(many >= 4);

	// stops too, unless SA_NOCLDSTOP
	many = 0;
	p = sh("kill -STOP $$; exit 3");
	UNTIL(many);
	T(last.si_code == CLD_STOPPED && last.si_status == SIGSTOP && waitpid(p, &st, WUNTRACED) == p && WIFSTOPPED(st));
	kill(p, SIGCONT);
	waitpid(p, &st, 0);
	UNTIL(many >= 2);
	a.sa_flags |= SA_NOCLDSTOP;
	sigaction(SIGCHLD, &a, NULL);
	many = 0;
	p = sh("kill -STOP $$; exit 3");
	T(waitpid(p, &st, WUNTRACED) == p && WIFSTOPPED(st) && !many);
	kill(p, SIGCONT);
	T(waitpid(p, &st, 0) == p && WEXITSTATUS(st) == 3);
	UNTIL(many);
	T(many == 1 && last.si_code == CLD_EXITED);
	// one that isn't kept: wait waits till all ended, & has none to give
	for (int k = 0; k < 3; k++) {
		struct sigaction gone = { .sa_flags = SA_NOCLDWAIT, .sa_handler = k == 1 ? SIG_IGN : SIG_DFL };
		if (!k) gone.sa_flags |= SA_SIGINFO, gone.sa_sigaction = info;
		sigaction(SIGCHLD, &gone, NULL);
		many = 0;
		p = sh("sleep 0.1; exit 3");
		T(wait(&st) == -1 && errno == ECHILD && kill(p, 0) == -1 && errno == ESRCH && many == !k);
	}
	signal(SIGCHLD, SIG_DFL);
	p = sh("exit 3");
	T(wait(&st) == p && WEXITSTATUS(st) == 3);

	// who sent it
	char b[20];
	snprintf(b, sizeof b, "%d", (int)getpid());
	setenv("P", b, 1);
	sigemptyset(&set);
	sigaddset(&set, SIGUSR1);
	sigprocmask(SIG_BLOCK, &set, NULL);
	p = sh("kill -USR1 $P");
	T(sigwaitinfo(&set, &i) == SIGUSR1 && i.si_pid == p && i.si_code == SI_USER);
	waitpid(p, &st, 0);

	// the mask goes to those we start, & to exec with what's waiting
	fflush(stdout);
	p = run(NULL, "./t", "m", NULL);
	waitpid(p, &st, 0);
	posix_spawnattr_t at;
	posix_spawnattr_init(&at);
	sigaddset(&set, SIGTERM);
	T(!posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSIGMASK) && !posix_spawnattr_setsigmask(&at, &set));
	p = run(&at, "./t", "m", NULL);
	waitpid(p, &st, 0);
	T(!posix_spawnattr_setsigmask(&at, &none));
	p = run(&at, "./t", "m", NULL);
	waitpid(p, &st, 0);
	// ours is as it was
	sigprocmask(SIG_BLOCK, NULL, &old);
	T(sigismember(&old, SIGUSR1) == 1 && !sigismember(&old, SIGTERM));
	// a shell in between keeps it for its own
	T(!posix_spawnattr_setsigmask(&at, &set));
	p = run(&at, "sh", "-c", "./t h; kill -TERM $$; ./t h");
	T(waitpid(p, &st, 0) == p && !st);

	// one that went on again
	a.sa_flags = SA_SIGINFO;
	sigaction(SIGCHLD, &a, NULL);
	p = sh("kill -STOP $$; sleep 9");
	T(waitpid(p, &st, WUNTRACED) == p && WIFSTOPPED(st) && !WIFCONTINUED(st) && !waitpid(p, &st, WNOHANG | WUNTRACED | WCONTINUED));
	kill(p, SIGCONT);
	T(waitpid(p, &st, WCONTINUED) == p && WIFCONTINUED(st) && !WIFSTOPPED(st) && !WIFSIGNALED(st) && !WIFEXITED(st) && !waitpid(p, &st, WNOHANG | WCONTINUED));
	sigprocmask(SIG_BLOCK, NULL, &old);
	T(last.si_code == CLD_CONTINUED && last.si_status == SIGCONT && last.si_pid == p);
	kill(p, SIGSTOP);
	T(!waitid(P_PID, p, &i, WEXITED | WSTOPPED) && i.si_code == CLD_STOPPED && !kill(p, SIGCONT) && !waitid(P_PID, p, &i, WEXITED | WCONTINUED) && i.si_code == CLD_CONTINUED && i.si_status == SIGCONT);
	// told once, unless WNOWAIT leaves it. WEXITED isn't needed for those that stop or go on
	siginfo_t j;
	T(waitid(P_PID, p, &i, WNOHANG) == -1 && errno == EINVAL && waitid(P_PID, p, &i, WNOWAIT) == -1 && errno == EINVAL && waitid(P_PID, p, &i, WEXITED | 64) == -1 && errno == EINVAL);
	T(!kill(p, SIGSTOP) && !waitid(P_PID, p, &i, WSTOPPED | WNOWAIT) && i.si_code == CLD_STOPPED && !waitid(P_PID, p, &j, WSTOPPED) && j.si_code == CLD_STOPPED && j.si_status == SIGSTOP && !waitid(P_PID, p, &j, WSTOPPED | WNOHANG) && !j.si_pid);
	T(!kill(p, SIGCONT) && !waitid(P_ALL, 0, &i, WCONTINUED | WNOWAIT) && i.si_pid == p && !waitid(P_PID, p, &j, WSTOPPED | WNOHANG) && !j.si_pid && !waitid(P_PID, p, &j, WCONTINUED) && j.si_code == CLD_CONTINUED && !waitid(P_PID, p, &j, WCONTINUED | WNOHANG) && !j.si_pid);
	// one that ended isn't given without WEXITED, nor is that it was stopped before
	pid_t e = sh("exit 6");
	T(!waitid(P_PID, e, &i, WEXITED | WNOWAIT) && i.si_pid == e && i.si_code == CLD_EXITED && i.si_status == 6 && !waitid(P_PID, e, &j, WSTOPPED | WCONTINUED | WNOHANG) && !j.si_pid);
	T(!waitid(P_PID, e, &i, WEXITED | WNOWAIT | WNOHANG) && i.si_pid == e && waitpid(e, &st, 0) == e && WEXITSTATUS(st) == 6 && waitid(P_PID, e, &i, WEXITED | WNOWAIT) == -1 && errno == ECHILD);
	e = sh("kill -STOP $$");
	T(!waitid(P_PID, e, &i, WSTOPPED | WNOWAIT) && !kill(e, SIGKILL) && !waitid(P_PID, e, &i, WEXITED | WNOWAIT) && i.si_code == CLD_KILLED && !waitid(P_PID, e, &i, WSTOPPED | WNOHANG) && !i.si_pid && waitpid(e, &st, 0) == e);
	// one that goes on when it wasn't stopped tells nothing
	kill(p, SIGCONT);
	T(!waitpid(p, &st, WNOHANG | WCONTINUED));
	kill(p, SIGKILL);
	T(waitpid(p, &st, 0) == p && waitpid(p, &st, 64) == -1 && errno == EINVAL);
	signal(SIGCHLD, SIG_DFL);

	// waits by group: 0 is ours
	pid_t q, r;
	T(!posix_spawnattr_setflags(&at, POSIX_SPAWN_SETPGROUP) && !posix_spawnattr_setpgroup(&at, 0));
	p = run(&at, "sh", "-c", "sleep 0.1; exit 4");
	T(!posix_spawnattr_setpgroup(&at, p));
	q = run(&at, "sleep", "0", NULL);
	r = sh("exit 5");
	T(waitpid(0, &st, 0) == r && WEXITSTATUS(st) == 5 && waitpid(0, &st, 0) == -1 && errno == ECHILD);
	T(waitpid(-p, &st, 0) == q && !st && !waitpid(-p, &st, WNOHANG) && !waitid(P_PGID, p, &i, WEXITED) && i.si_pid == p && i.si_status == 4);
	T(waitpid(-p, &st, 0) == -1 && errno == ECHILD && waitid(P_PGID, -5, &i, WEXITED) == -1 && errno == EINVAL);
	T(!posix_spawnattr_setpgroup(&at, 0));

	// stopped ones that no one could have go on get HUP & CONT when their parent ends
	T(!posix_spawnattr_setflags(&at, 0));
	p = run(NULL, "./t", "orphan", NULL);
	T(waitpid(p, &st, 0) == p && !st);
	int f;
	for (int n = 0; (f = open("hup", O_RDONLY)) < 0 && n < 200; n++) nanosleep(&(struct timespec){ 0, 10000000 }, NULL);
	T(f >= 0 && !close(f) && !unlink("hup"));

	// groups
	T(!posix_spawnattr_setflags(&at, POSIX_SPAWN_SETPGROUP) && !posix_spawnattr_setsigmask(&at, &none));
	p = run(&at, "sleep", "9", NULL);
	T(getpgid(p) == p && getpgid(0) == getpgrp() && getpgid(99999) == -1 && errno == ESRCH && getsid(p) == getsid(0));
	T(setpgid(p, p) == -1 && errno == EACCES && setpgid(99999, 0) == -1 && errno == ESRCH && setpgid(0, 99999) == -1 && errno == EPERM && setpgid(0, -1) == -1 && errno == EINVAL);
	T(!setpgid(0, p) && getpgrp() == p && !setpgid(0, 0) && getpgrp() == getpid());
	T(setsid() == -1 && errno == EPERM && !setpgid(0, p) && setsid() == getpid() && getsid(0) == getpid() && getpgrp() == getpid() && setpgid(0, p) == -1 && errno == EPERM);
	T(!kill(-p, SIGKILL) && waitpid(p, &st, 0) == p && WTERMSIG(st) == SIGKILL);
	T(!posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSID));
	p = run(&at, "sleep", "9", NULL);
	T(getsid(p) == p && getpgid(p) == p && !kill(p, SIGKILL) && waitpid(p, &st, 0) == p);

	puts(bad ? "bad" : "all right");
	fflush(stdout);
	signal(SIGUSR1, usr1);
	sigaddset(&set, SIGTERM);
	sigprocmask(SIG_SETMASK, &set, NULL);
	raise(SIGTERM);
	sigpending(&old);
	T(sigismember(&old, SIGTERM));
	T(execl("./nosuch", "t", NULL) == -1 && !sigpending(&old) && sigismember(&old, SIGTERM));
	execl("./t", "t", "m", NULL);
}
X
ok 0 '' c17 -o t t.c
ok 0 '010 0\n110 0\n000 0\nheld\nheld\nall right\n110 1\n' sh -c './t; :'
