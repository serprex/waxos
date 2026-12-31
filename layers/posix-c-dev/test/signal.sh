# signals from outside & from the program itself, waits for them, & stopped programs
cat >t.c <<'X'
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <setjmp.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
extern char **environ;
static volatile int got, many, from;
static void handler(int s) { got = s; many++; }
static void info(int s, siginfo_t *i, void *u) { (void)u; got = s; from = i->si_pid; }
static sigset_t before;
static void context(int s, siginfo_t *i, void *u) {
	(void)s; (void)i;
	sigset_t *m = &((ucontext_t *)u)->uc_sigmask;
	before = *m;
	sigaddset(m, SIGWINCH);
	sigaddset(m, SIGKILL);
}
static sigjmp_buf env;
static void jump(int s) { siglongjmp(env, s); }
// has sh run cmd, with our pid in $P
static pid_t sh(const char *cmd) {
	pid_t p = 0;
	char b[20];
	snprintf(b, sizeof b, "%d", (int)getpid());
	setenv("P", b, 1);
	T(!posix_spawnp(&p, "sh", NULL, NULL, (char *[]){ "sh", "-c", (char *)cmd, NULL }, environ));
	return p;
}
static long ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000 + t.tv_nsec / 1000000; }
static void act(int s, void (*f)(int), int fl) { struct sigaction a = { .sa_handler = f, .sa_flags = fl }; sigaction(s, &a, NULL); }

int main(int argc, char **argv) {
	int fd[2], st;
	char b[100];
	sigset_t set, none, old;
	sigemptyset(&none);
	if (argc > 1) {
		// what it was started with
		struct sigaction a;
		sigaction(SIGTERM, NULL, &a);
		printf("%s\n", a.sa_handler == SIG_IGN ? "ignored" : "default");
		return 0;
	}
	(void)argv;

	// pause, & a call that's cut short
	act(SIGUSR1, handler, 0);
	pid_t p = sh("sleep 0.1; kill -USR1 $P");
	T(pause() == -1 && errno == EINTR && got == SIGUSR1);
	while (waitpid(p, &st, 0) < 0) ;
	pipe(fd);
	got = 0;
	p = sh("sleep 0.1; kill -USR1 $P");
	T(read(fd[0], b, 9) == -1 && errno == EINTR && got == SIGUSR1);
	T(waitpid(p, &st, 0) == p && !st);
	// one that isn't, with SA_RESTART
	act(SIGUSR1, handler, SA_RESTART);
	got = 0;
	posix_spawn_file_actions_t fa;
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_adddup2(&fa, fd[1], 1);
	T(!posix_spawnp(&p, "sh", &fa, NULL, (char *[]){ "sh", "-c", "sleep 0.1; kill -USR1 $P; sleep 0.1; echo hi", NULL }, environ));
	T(read(fd[0], b, 9) == 3 && got == SIGUSR1);
	T(waitpid(p, &st, 0) == p);
	// sleeps & poll never go on
	struct timespec left = {0};
	p = sh("sleep 0.1; kill -USR1 $P");
	T(nanosleep(&(struct timespec){ 5 }, &left) == -1 && errno == EINTR && left.tv_sec == 4);
	waitpid(p, &st, 0);
	p = sh("sleep 0.1; kill -USR1 $P");
	T(sleep(9) == 8);
	waitpid(p, &st, 0);
	p = sh("sleep 0.1; kill -USR1 $P");
	T(poll(NULL, 0, 5000) == -1 && errno == EINTR);
	waitpid(p, &st, 0);
	p = sh("sleep 0.1; kill -USR1 $P");
	T(select(0, NULL, NULL, NULL, NULL) == -1 && errno == EINTR);
	waitpid(p, &st, 0);

	// held ones end no call, & wait their turn
	sigemptyset(&set);
	sigaddset(&set, SIGUSR1);
	sigprocmask(SIG_BLOCK, &set, &old);
	T(!sigismember(&old, SIGUSR1));
	got = 0;
	p = sh("kill -USR1 $P");
	long t = ms();
	T(!nanosleep(&(struct timespec){ 0, 300000000 }, NULL) && ms() - t >= 299 && !got);
	waitpid(p, &st, 0);
	T(!sigpending(&old) && sigismember(&old, SIGUSR1) == 1);
	T(sigsuspend(&none) == -1 && errno == EINTR && got == SIGUSR1);
	T(!sigpending(&old) && !sigismember(&old, SIGUSR1));
	sigprocmask(SIG_BLOCK, NULL, &old);
	T(sigismember(&old, SIGUSR1) == 1);
	got = 0;
	p = sh("sleep 0.1; kill -USR1 $P");
	T(ppoll(NULL, 0, NULL, &none) == -1 && errno == EINTR && got == SIGUSR1);
	waitpid(p, &st, 0);
	// sigwait & kin take them with no handler run
	got = 0;
	int s = 0;
	siginfo_t i;
	p = sh("sleep 0.1; kill -USR1 $P");
	T(!sigwait(&set, &s) && s == SIGUSR1 && !got);
	waitpid(p, &st, 0);
	raise(SIGUSR1);
	T(sigwaitinfo(&set, &i) == SIGUSR1 && i.si_signo == SIGUSR1 && i.si_code == SI_USER && i.si_pid == getpid() && !got);
	t = ms();
	T(sigtimedwait(&set, &i, &(struct timespec){ 0, 50000000 }) == -1 && errno == EAGAIN && ms() - t >= 49);
	T(sigtimedwait(&set, &i, &(struct timespec){ 0, -1 }) == -1 && errno == EINVAL);
	// & with the default, a held one doesn't end us
	act(SIGUSR1, SIG_DFL, 0);
	raise(SIGUSR1);
	T(!sigwait(&set, &s) && s == SIGUSR1);
	act(SIGUSR1, handler, 0);
	sigprocmask(SIG_SETMASK, &none, NULL);

	// a handler's own signal is held while it runs, & siglongjmp puts the mask back
	act(SIGUSR2, jump, 0);
	int r = sigsetjmp(env, 1);
	if (!r) raise(SIGUSR2);
	sigprocmask(SIG_BLOCK, NULL, &old);
	T(r == SIGUSR2 && !sigismember(&old, SIGUSR2));
	struct sigaction a = { .sa_sigaction = info, .sa_flags = SA_SIGINFO | SA_RESETHAND };
	sigaction(SIGUSR2, &a, NULL);
	raise(SIGUSR2);
	sigaction(SIGUSR2, NULL, &a);
	T(got == SIGUSR2 && from == getpid() && a.sa_handler == SIG_DFL);
	// its third argument has the mask from before, which it can change
	a = (struct sigaction){ .sa_sigaction = context, .sa_flags = SA_SIGINFO };
	sigaction(SIGUSR2, &a, NULL);
	sigprocmask(SIG_BLOCK, &set, NULL);
	raise(SIGUSR2);
	sigprocmask(SIG_SETMASK, &none, &old);
	T(before == (set | none) && !sigismember(&old, SIGUSR2) && sigismember(&old, SIGWINCH) && !sigismember(&old, SIGKILL));
	T(sigaction(SIGKILL, &a, NULL) == -1 && errno == EINVAL && signal(99, handler) == SIG_ERR);
	many = 0;
	T(!kill(getpid(), SIGUSR1) && many == 1 && !raise(SIGWINCH) && !raise(SIGCHLD));

	// what we ignore, those we start do too, unless told not to
	signal(SIGTERM, SIG_IGN);
	raise(SIGTERM);
	fflush(stdout);
	system("./t x");
	posix_spawnattr_t at;
	posix_spawnattr_init(&at);
	sigemptyset(&set);
	sigaddset(&set, SIGTERM);
	T(!posix_spawnattr_setsigdefault(&at, &set) && !posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETPGROUP));
	T(!posix_spawn(&p, "./t", NULL, &at, (char *[]){ "t", "x", NULL }, environ) && waitpid(p, &st, 0) == p);
	sigaction(SIGTERM, NULL, &a);
	T(a.sa_handler == SIG_IGN && posix_spawnattr_setflags(&at, 0x4000) == EINVAL);

	// one in a group of its own, stopped & started again
	T(!posix_spawnattr_setflags(&at, POSIX_SPAWN_SETPGROUP) && !posix_spawnp(&p, "sleep", NULL, &at, (char *[]){ "sleep", "0.3", NULL }, environ));
	T(!kill(-p, SIGSTOP) && waitpid(p, &st, WUNTRACED) == p && WIFSTOPPED(st) && WSTOPSIG(st) == SIGSTOP && !WIFEXITED(st) && !WIFSIGNALED(st));
	kill(p, SIGCONT);
	T(waitpid(p, &st, WUNTRACED) == p && WIFEXITED(st) && !WEXITSTATUS(st) && getpgrp() != p && getpgid(0) == getpgrp());
	p = sh("kill -STOP $$");
	T(!waitid(P_PID, p, &i, WEXITED | WSTOPPED) && i.si_code == CLD_STOPPED && i.si_status == SIGSTOP && i.si_pid == p);
	kill(p, SIGKILL);
	kill(p, SIGCONT);
	T(!waitid(P_PID, p, &i, WEXITED) && i.si_code == CLD_KILLED && i.si_status == SIGKILL);

	T(!sig2str(SIGTERM, b) && !strcmp(b, "TERM") && sig2str(0, b) && sig2str(999, b));
	T(!str2sig("WINCH", &s) && s == SIGWINCH && !str2sig("9", &s) && s == 9 && str2sig("SIGTERM", &s) && str2sig("9x", &s) && str2sig("", &s) && str2sig("0", &s));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'ignored\ndefault\nall right\n' ./t
# the default, for ones sent to itself
printf '#include <signal.h>\n#include <stdio.h>\nint main(void) { raise(SIGTERM); puts("no"); }\n' >dfl.c
ok 0 '' c17 -o dfl dfl.c
ok 143 '' ./dfl
printf '#include <signal.h>\n#include <stdlib.h>\n#include <unistd.h>\nstatic void h(int s) { write(1, "h\\n", 2); }\nint main(void) { sigset_t m; sigfillset(&m); sigprocmask(SIG_BLOCK, &m, NULL); signal(SIGABRT, h); abort(); }\n' >a.c
ok 0 '' c17 -o a a.c
ok 134 'h\n' ./a
printf '#include <signal.h>\nint main(void) { psignal(SIGHUP, "me"); }\n' >p.c
ok 0 '' c17 -o p p.c
bad 0 '' ./p
# sigprocmask that changes nothing still has one that waits come, in a loop with no other calls that would
printf '#include <signal.h>\n#include <time.h>\n#include <unistd.h>\nstatic volatile sig_atomic_t rang;\nstatic void h(int s) { rang = 1; }\nint main(void) { sigset_t m; time_t t = time(NULL); sigemptyset(&m); signal(SIGALRM, h); alarm(1); while (!rang && time(NULL) - t < 5) sigprocmask(SIG_BLOCK, &m, NULL); return !rang; }\n' >m.c
ok 0 '' c17 -o m m.c
ok 0 '' ./m
