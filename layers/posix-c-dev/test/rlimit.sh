# getrlimit & setrlimit, which are sh's ulimit
cat >t.c <<'X'
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/resource.h>
#include <sys/wait.h>
#if RLIM_INFINITY <= 0 || RLIM_SAVED_MAX != RLIM_INFINITY || RLIM_SAVED_CUR != RLIM_INFINITY
#error RLIM_INFINITY
#endif
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static int set(int k, rlim_t cur, rlim_t max) { return setrlimit(k, &(struct rlimit){ cur, max }); }
static int is(int k, rlim_t cur, rlim_t max) {
	struct rlimit l;
	return !getrlimit(k, &l) && l.rlim_cur == cur && l.rlim_max == max;
}
int main(int argc, char **argv) {
	// as the child that has some high ones
	if (argc > 1) return fcntl(200, F_GETFD) < 0 || fcntl(2000, F_GETFD) < 0 || fcntl(OPEN_MAX - 1, F_GETFD) < 0 || fcntl(300, F_GETFD) >= 0;
	static const int all[] = { RLIMIT_CORE, RLIMIT_DATA, RLIMIT_FSIZE, RLIMIT_NOFILE, RLIMIT_STACK, RLIMIT_AS, RLIMIT_CPU };
	struct rlimit l;
	for (int i = 0; i < 7; i++) T(!getrlimit(all[i], &l) && l.rlim_cur <= l.rlim_max && !setrlimit(all[i], &l));
	T(getrlimit(99, &l) == -1 && errno == EINVAL && setrlimit(-1, &l) == -1 && errno == EINVAL);
	T(is(RLIMIT_CORE, RLIM_INFINITY, RLIM_INFINITY) && !set(RLIMIT_CORE, 0, 5) && is(RLIMIT_CORE, 0, 5));
	T(set(RLIMIT_CORE, 6, 5) == -1 && errno == EINVAL && is(RLIMIT_CORE, 0, 5));

	// one more than the highest fd. libc has some of the system's own, so open can fail before that
	T(is(RLIMIT_NOFILE, OPEN_MAX, OPEN_MAX) && set(RLIMIT_NOFILE, 9, OPEN_MAX + 1) == -1 && errno == EPERM);
	int s, many[3000], fd, last = -1;
	for (int i = 0; i < 3000; i++) T((many[i] = i % 2 ? open("/dev/null", O_RDONLY) : dup(0)) == (i ? many[i - 1] + 1 : 3));
	for (int i = 0; i < 3000; i++) T(!close(many[i]));
	T(dup(0) == 3 && !close(3) && dup2(0, OPEN_MAX) == -1 && errno == EBADF);
	T(dup2(0, 200) == 200 && dup2(0, 2000) == 2000 && dup2(0, OPEN_MAX - 1) == OPEN_MAX - 1 && fcntl(0, F_DUPFD, OPEN_MAX - 1) == -1 && errno == EMFILE);
	if (!fork()) { execl(argv[0], argv[0], "kid", NULL); _exit(9); }
	T(wait(&s) > 0 && !s && !close(200) && !close(2000) && !close(OPEN_MAX - 1));
	T(!set(RLIMIT_NOFILE, 10, OPEN_MAX));
	while ((fd = open("/dev/null", O_RDONLY)) >= 0) last = fd;
	T(errno == EMFILE && last > 4 && last < 10);
	while ((fd = dup(0)) >= 0) last = fd;
	T(errno == EMFILE && last == 9 && dup2(0, 10) == -1 && errno == EBADF && dup2(0, 9) == 9);
	for (; last > 2; last--) close(last);
	T(!set(RLIMIT_NOFILE, OPEN_MAX, OPEN_MAX) && dup2(0, 10) == 10 && !close(10));

	signal(SIGXFSZ, SIG_IGN);
	T((fd = open("f", O_WRONLY | O_CREAT, 0600)) >= 0 && !set(RLIMIT_FSIZE, 3, RLIM_INFINITY) && write(fd, "abcde", 5) == 3 && write(fd, "x", 1) == -1 && errno == EFBIG);
	T(!set(RLIMIT_FSIZE, RLIM_INFINITY, RLIM_INFINITY) && write(fd, "x", 1) == 1);

	// a child has them too, & they stay with exec
	T(!set(RLIMIT_FSIZE, 1024, 2048) && !fflush(stdout));
	if (!fork()) _exit(!is(RLIMIT_FSIZE, 1024, 2048));
	T(wait(&s) > 0 && !s);
	T(!system("ulimit -f; ulimit -Hf"));
	// XCPU comes at the limit, even to one that makes no calls, & KILL at the most
	for (int i = 0; i < 2; i++) {
		if (!fork()) {
			if (i) signal(SIGXCPU, SIG_IGN);
			set(RLIMIT_CPU, 1, 1 + i);
			for (volatile int n = 0;; n++) ;
		}
		T(wait(&s) > 0 && WIFSIGNALED(s) && WTERMSIG(s) == (i ? SIGKILL : SIGXCPU));
	}
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 '2\n4\nall right\n' ./t
cat >m.c <<'X'
#include <errno.h>
#include <stdlib.h>
#include <sys/resource.h>
int main(void) {
	struct rlimit l = { 16 << 20, RLIM_INFINITY };
	return setrlimit(RLIMIT_AS, &l) || malloc(64 << 20) || errno != ENOMEM;
}
X
ok 0 '' c17 -o m m.c
ok 0 '' ./m
