# exec & posix_spawn: argv[0], & files that aren't programs
cat >t.c <<'E'
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
extern char **environ;
static int file(const char *p, const char *text) {
	int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0755);
	return fd < 0 || write(fd, text, strlen(text)) != (ssize_t)strlen(text) || close(fd);
}
static int ended(pid_t p) { int st; return waitpid(p, &st, 0) == p && WIFEXITED(st) ? WEXITSTATUS(st) : -1; }
int main(int argc, char **argv) {
	pid_t p;
	if (!strcmp(argv[0], "a name")) return argc == 2 && !strcmp(argv[1], "x") ? 3 : 4;
	if (!*argv[0]) return 5;
	T(!posix_spawn(&p, "./t", NULL, NULL, (char *[]){ "a name", "x", NULL }, environ) && ended(p) == 3);
	T(!posix_spawn(&p, "./t", NULL, NULL, (char *[]){ "", NULL }, environ) && ended(p) == 5);
	if (!(p = fork())) { execv("./t", (char *[]){ "a name", "x", NULL }); _exit(9); }
	T(ended(p) == 3);
	T(!file("text", "exit $(($1 + 1))\n") && !file("empty", "") && !file("bad", "#!/bin/nosuch\n"));
	// only the p functions have sh run it
	errno = 0;
	T(execl("./text", "text", "6", (char *)NULL) == -1 && errno == ENOEXEC);
	errno = 0;
	T(execv("./empty", (char *[]){ "empty", NULL }) == -1 && errno == ENOEXEC);
	T(posix_spawn(&p, "./text", NULL, NULL, (char *[]){ "text", "6", NULL }, environ) == ENOEXEC);
	T(!posix_spawnp(&p, "./text", NULL, NULL, (char *[]){ "text", "6", NULL }, environ) && ended(p) == 7);
	if (!(p = fork())) { execlp("./text", "text", "7", (char *)NULL); _exit(99); }
	T(ended(p) == 8);
	// a file that's open, which may close on exec, or have no name any more. Its position doesn't matter
	for (int k = 0; k < 4; k++) {
		int fd = open(k & 1 ? "script" : "./t", O_CREAT | O_RDWR | (k & 2 ? O_CLOEXEC : 0), 0755), up = fcntl(fd, F_DUPFD, 20);
		if (k & 1) T(write(fd, "#!/bin/sh\nexit $(($1 + 1))\n", 27) == 27 && !unlink("script"));
		close(fd);
		if (k & 2) fcntl(up, F_SETFD, FD_CLOEXEC);
		lseek(up, 0, SEEK_END);
		if (!(p = fork())) { fexecve(up, k & 1 ? (char *[]){ "script", "6", NULL } : (char *[]){ "a name", "x", NULL }, environ); _exit(9); }
		// sh can't read a script that was closed
		T(ended(p) == (k == 3 ? 126 : k & 1 ? 7 : 3));
		close(up);
	}
	int fd = open("text", O_RDONLY);
	errno = 0;
	T(fexecve(fd, (char *[]){ "text", NULL }, environ) == -1 && errno == ENOEXEC && !lseek(fd, 0, SEEK_CUR));
	T(fexecve(99, argv, environ) == -1 && errno == EBADF && !fchmod(fd, 0644) && fexecve(fd, argv, environ) == -1 && errno == EACCES);
	close(fd);
	T(!unlink("text") && !unlink("empty") && !unlink("bad"));
	return bad;
}
E
ok 0 '' c17 -o t t.c
ok 0 '' ./t
