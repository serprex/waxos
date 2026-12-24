# fork: what the child has is a copy, but for open files. How they end, signals, setjmp, stdio & exec
cat >t.c <<'X'
#include <errno.h>
#include <fcntl.h>
#include <setjmp.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/times.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
// runs what follows in a child, whose T's count
#define CHILD(p) if (fflush(stdout), !((p) = fork()))
#define DONE do { fflush(stdout); _exit(bad); } while (0)
static int ended(pid_t p) {
	int st;
	return waitpid(p, &st, 0) == p && WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}
static int global = 1;
static volatile int many;
static void usr1(int s) { (void)s; many++; }
static pid_t (*volatile call)(void) = fork;

static pid_t kid;
static void forks(int s) { (void)s; kid = _Fork(); }
// forks n calls deep, in the middle of an expression
static int deep(int n) {
	int here[4] = { n, n + 1, n + 2, n + 3 };
	int r = n ? n + deep(n - 1) : (kid = call(), 0);
	return r + here[0] + here[3] - 2 * n - 3;
}

int main(void) {
	int st, fd[2], f;
	char b[16];
	pid_t p, up = getpid();
	int local = 1, *heap = malloc(sizeof *heap);
	*heap = 1;

	T(deep(200) == 200 * 201 / 2);
	if (!kid) DONE;
	// a pid of -1 below would have kill end all there is
	if (kid < 0) { perror("fork"); return 1; }
	T(!ended(kid));

	// what one writes the other doesn't see
	T(!pipe(fd));
	CHILD(p) {
		close(fd[1]);
		T(read(fd[0], b, 1) == 1 && global == 1 && local == 1 && *heap == 1);
		global = local = *heap = 3;
		T(getppid() == up && getpid() != up && getpgrp() == getpgid(up) && getsid(0) == getsid(up));
		// it ends when the last who can write has closed it
		T(!read(fd[0], b, 1));
		DONE;
	}
	T(p > 0);
	global = local = *heap = 2;
	T(write(fd[1], "x", 1) == 1 && !close(fd[1]) && !ended(p) && global == 2 && local == 2 && *heap == 2);
	close(fd[0]);

	// a file's position is shared, & so is its description
	T((f = open("f", O_RDWR | O_CREAT | O_TRUNC, 0644)) >= 0 && write(f, "abcdef", 6) == 6 && !lseek(f, 0, SEEK_SET));
	int g = fcntl(f, F_DUPFD_CLOEXEC, 20);
	CHILD(p) {
		T(read(f, b, 2) == 2 && !memcmp(b, "ab", 2) && fcntl(g, F_GETFD) == FD_CLOEXEC);
		T(fcntl(f, F_SETFL, O_APPEND) != -1 && !close(f));
		DONE;
	}
	T(!ended(p) && read(f, b, 2) == 2 && !memcmp(b, "cd", 2) && fcntl(f, F_GETFL) & O_APPEND);
	// record locks aren't passed on
	struct flock l = { .l_type = F_WRLCK, .l_whence = SEEK_SET };
	T(!fcntl(f, F_SETLK, &l));
	CHILD(p) {
		T(fcntl(f, F_SETLK, &l) == -1 && (errno == EAGAIN || errno == EACCES));
		T(!close(f));
		DONE;
	}
	T(!ended(p));

	// the dir & umask are the same, then its own
	umask(027);
	T(!mkdir("d", 0755));
	CHILD(p) {
		T(!chdir("d") && umask(0) == 027);
		DONE;
	}
	T(!ended(p) && !access("d", F_OK) && umask(022) == 027 && !rmdir("d"));

	// handlers & the mask are passed on, but not what's waiting, nor timers
	sigset_t set, old;
	sigemptyset(&set);
	sigaddset(&set, SIGUSR1);
	signal(SIGUSR1, usr1);
	signal(SIGUSR2, SIG_IGN);
	sigprocmask(SIG_BLOCK, &set, NULL);
	raise(SIGUSR1);
	timer_t t;
	struct itimerspec at = { .it_value.tv_sec = 100 };
	T(!timer_create(CLOCK_MONOTONIC, NULL, &t) && !timer_settime(t, 0, &at, NULL));
	alarm(100);
	CHILD(p) {
		T(!sigpending(&old) && !sigismember(&old, SIGUSR1) && !sigprocmask(SIG_BLOCK, NULL, &old) && sigismember(&old, SIGUSR1));
		T(!alarm(0) && timer_gettime(t, &at) == -1 && errno == EINVAL);
		raise(SIGUSR2);
		sigprocmask(SIG_UNBLOCK, &set, NULL);
		T(!many && !raise(SIGUSR1) && many == 1);
		DONE;
	}
	T(!ended(p) && !many && alarm(0) > 90 && !timer_delete(t));
	T(!sigpending(&old) && sigismember(&old, SIGUSR1) && !sigprocmask(SIG_UNBLOCK, &set, NULL) && many == 1);
	// one the parent sends gets to the child's handler
	CHILD(p) { while (many < 2) pause(); DONE; }
	T(p > 0 && !kill(p, SIGUSR1) && !ended(p) && many == 1);
	CHILD(p) for (;;) ;
	T(p > 0 && !kill(p, SIGKILL) && waitpid(p, &st, 0) == p && WIFSIGNALED(st) && WTERMSIG(st) == SIGKILL);

	// in a handler
	signal(SIGUSR2, forks);
	T(!raise(SIGUSR2));
	if (!kid) DONE;
	T(kid > 0 && !ended(kid));

	// it has used no time, & has no children
	CHILD(p) {
		struct tms m;
		T(times(&m) != -1 && !m.tms_cutime && !m.tms_cstime && wait(&st) == -1 && errno == ECHILD);
		DONE;
	}
	T(!ended(p));

	// back to before it was forked
	jmp_buf j;
	volatile pid_t q = -1;
	if (!setjmp(j)) {
		fflush(stdout);
		if (!(q = fork())) longjmp(j, 5);
		T(!ended(q));
	} else {
		T(!q);
		DONE;
	}

	// many at a time, & one that forks & ends first
	static pid_t all[100];
	for (int i = 0; i < 100; i++) CHILD(all[i]) _exit(i);
	for (int i = 0; i < 100; i++) T(all[i] > 0 && ended(all[i]) == i);
	T(wait(&st) == -1 && errno == ECHILD);
	T(!pipe(fd));
	CHILD(p) {
		CHILD(p) {
			while (getppid() == up) nanosleep(&(struct timespec){ 0, 1000000 }, NULL);
			write(fd[1], "late", 4);
			_exit(0);
		}
		_exit(p < 0);
	}
	T(!ended(p) && !close(fd[1]) && read(fd[0], b, 4) == 4 && !memcmp(b, "late", 4));

	// kill 0 is for the caller's group. A parent can move a child till that calls exec
	CHILD(p) {
		pid_t in, out, k;
		T(!setpgid(0, 0));
		CHILD(in) { pause(); _exit(0); }
		CHILD(out) { pause(); _exit(0); }
		T(!setpgid(out, 0) && getpgid(out) == out && getpgid(in) == getpid());
		signal(SIGTERM, SIG_IGN);
		CHILD(k) { T(!kill(0, SIGTERM)); DONE; }
		T(!ended(k));
		T(waitpid(in, &st, 0) == in && WIFSIGNALED(st) && WTERMSIG(st) == SIGTERM);
		T(!waitpid(out, &st, WNOHANG) && !kill(-out, SIGTERM) && waitpid(out, &st, 0) == out && WIFSIGNALED(st));
		char *argv[] = { "sleep", "9", NULL }, *env[] = { NULL };
		T(!posix_spawnp(&k, "sleep", NULL, NULL, argv, env));
		T(setpgid(k, k) == -1 && errno == EACCES);
		T(!kill(k, SIGKILL) && waitpid(k, &st, 0) == k);
		DONE;
	}
	T(!ended(p));

	// text that stdio still holds is written by both
	puts(bad ? "bad" : "all right");
	fflush(stdout);
	printf("twice ");
	if (!(p = fork())) exit(0);
	T(!ended(p));
	fflush(stdout);
	CHILD(p) { execlp("echo", "echo", "exec", (char *)NULL); _exit(127); }
	T(!ended(p));
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\ntwice twice exec\n' ./t
