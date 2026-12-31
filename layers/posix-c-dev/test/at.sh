# paths from a dir's fd, fifos that don't wait, modes by fd, & file locks
cat >t.c <<'X'
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
extern char **environ;
static void handler(int s) { (void)s; }
static int mode(const char *p) { struct stat s; return lstat(p, &s) ? -1 : (int)(s.st_mode & 07777); }
static int lock(int fd, int cmd, int type, long at, long n) { return fcntl(fd, cmd, &(struct flock){ type, SEEK_SET, at, n }); }
// what the lock in the way is, as text
static const char *who(int fd, int cmd, int type, long at, long n) {
	static char b[80];
	struct flock l = { type, SEEK_SET, at, n };
	if (fcntl(fd, cmd, &l)) return "error";
	snprintf(b, sizeof b, "%d %d %d %d", l.l_type, (int)l.l_start, (int)l.l_len, l.l_pid == -1 ? -1 : l.l_pid == getppid());
	return b;
}
static int run(char *a, char *b) {
	pid_t p;
	int st;
	fflush(stdout);
	T(!posix_spawn(&p, "./t", NULL, NULL, (char *[]){ "t", a, b, NULL }, environ) && waitpid(p, &st, 0) == p);
	return st;
}

int main(int argc, char **argv) {
	struct stat s;
	char b[4200], c[4200];
	int fd = open("x", O_RDWR | O_CREAT, 0644);
	if (argc > 1) {
		if (*argv[1] == 'n') return fcntl(0, F_GETFL) & O_NONBLOCK && read(0, b, 9) == -1 && errno == EAGAIN && !fcntl(0, F_SETFL, 0) ? 0 : puts("waits");
		// has byte 1, then wants byte 0, which the one that started it has
		if (*argv[1] == 'd') {
			T(!lock(fd, F_SETLK, F_WRLCK, 1, 1));
			kill(getppid(), SIGUSR1);
			T(!lock(fd, F_SETLKW, F_WRLCK, 0, 1));
			return bad;
		}
		// another program, looking at the locks of the one that started it
		if (*argv[1] == 'w') {
			// it goes when that one ends its wait
			T(!lock(fd, F_SETLKW, F_WRLCK, 0, 0));
			return bad;
		}
		if (*argv[1] == 'k') { lock(fd, F_SETLK, F_WRLCK, 0, 0); kill(getppid(), SIGUSR1); sleep(9); }
		return strcmp(who(fd, F_GETLK, F_WRLCK, 0, 0), argv[1]) ? puts(who(fd, F_GETLK, F_WRLCK, 0, 0)) : 0;
	}
	mkdir("at.d", 0755);
	int d = open("at.d", O_SEARCH | O_DIRECTORY);

	// a new file from a dir's fd can be a program
	umask(022);
	close(openat(d, "run", O_WRONLY | O_CREAT, 0755));
	T(mode("at.d/run") == 0755);
	close(openat(d, "run", O_WRONLY | O_CREAT, 0700));
	T(mode("at.d/run") == 0755 && !mkdirat(d, "tmp", 01777) && mode("at.d/tmp") == 01755);
	int f = open("at.d/run", O_RDONLY);
	T(!fchmod(f, 0640) && mode("at.d/run") == 0640 && !fchmod(d, 0700) && mode("at.d") == 0700 && fchmod(99, 0) == -1 && errno == EBADF && !fchown(f, -1, -1));
	int p[2];
	pipe(p);
	T(fchmod(p[0], 0600) == -1 && errno == EINVAL);
	symlink("run", "at.d/l");
	T(!fstatat(d, "l", &s, 0) && S_ISREG(s.st_mode) && !fstatat(d, "l", &s, AT_SYMLINK_NOFOLLOW) && S_ISLNK(s.st_mode) && !fstatat(AT_FDCWD, "x", &s, 0));
	T(fstatat(d, "no", &s, 0) == -1 && errno == ENOENT && fstatat(d, "", &s, 0) == -1 && errno == ENOENT && fstatat(f, "x", &s, 0) == -1 && errno == ENOTDIR && fstatat(99, "x", &s, 0) == -1 && errno == EBADF && fstatat(d, "l", &s, 7) == -1 && errno == EINVAL);
	T(!fchmodat(d, "l", 0755, 0) && mode("at.d/run") == 0755 && fchmodat(d, "l", 0, AT_SYMLINK_NOFOLLOW) == -1 && errno == EOPNOTSUPP && !fchmodat(d, "run", 0600, AT_SYMLINK_NOFOLLOW) && mode("at.d/run") == 0600);
	T(!fchownat(d, "l", -1, -1, AT_SYMLINK_NOFOLLOW) && !faccessat(d, "run", R_OK, 0) && faccessat(d, "run", X_OK, AT_EACCESS) == -1 && errno == EACCES && !mkfifoat(d, "p", 0600) && !fstatat(d, "p", &s, 0) && S_ISFIFO(s.st_mode));
	memset(c, 'a', 4199);
	T(fstatat(d, c, &s, 0) == -1 && errno == ENAMETOOLONG);

	// there & back
	getcwd(b, sizeof b);
	int here = open(".", O_RDONLY);
	T(!fchdir(d) && !stat("run", &s) && !fchdir(here) && getcwd(c, sizeof c) && !strcmp(b, c) && fchdir(f) == -1 && errno == ENOTDIR && fchdir(99) == -1 && errno == EBADF);
	// it's still the same dir under another name
	T(!rename("at.d", "at.e") && !mkdir("at.d", 0755) && !fstatat(d, "run", &s, 0) && !faccessat(d, "l", F_OK, 0));
	int g = openat(d, "tmp", O_RDONLY | O_DIRECTORY), h = openat(d, "new", O_WRONLY | O_CREAT, 0644);
	T(g >= 0 && h >= 0 && !close(h) && !stat("at.e/new", &s) && stat("at.d/new", &s) == -1 && !unlinkat(d, "new", 0));
	T(!fchdir(d) && getcwd(c, sizeof c) && !strcmp(c + strlen(c) - 5, "/at.e") && !fchdir(here));
	T(!fchmod(d, 0711) && mode("at.e") == 0711 && mode("at.d") == 0755);
	DIR *dir = fdopendir(dup(d));
	int seen = 0;
	for (struct dirent *e; (e = readdir(dir)); ) seen += !strcmp(e->d_name, "run") + !strcmp(e->d_name, "tmp");
	T(seen == 2 && !closedir(dir));
	// also when one it's in was renamed
	T(!renameat(AT_FDCWD, "at.e", AT_FDCWD, "at.d") && !fchdir(g) && getcwd(c, sizeof c) && !strcmp(c + strlen(c) - 9, "/at.d/tmp") && !fchdir(here));
	// one that's gone has nothing in it, also when there's a new one by its name
	T(!rmdir("at.d/tmp") && !mkdir("at.d/tmp", 0755) && !fstat(g, &s) && S_ISDIR(s.st_mode) && openat(g, "x", O_WRONLY | O_CREAT, 0644) == -1 && errno == ENOENT && !close(g));
	posix_spawn_file_actions_t fa;
	pid_t pid;
	int st;
	// the current dir is known the same way, also to a program we start
	T(!mkdir("at.d/c", 0755) && !mkdir("at.d/c/d", 0755) && !symlink("c", "at.d/s") && !chdir("at.d/s/d") && !close(open("in", O_WRONLY | O_CREAT, 0644)));
	T(!renameat(here, "at.d/c", here, "at.d/e") && !stat("in", &s) && !stat("../d/in", &s) && getcwd(c, sizeof c) && !strcmp(c + strlen(c) - 9, "/at.d/e/d"));
	T(!posix_spawnp(&pid, "test", NULL, NULL, (char *[]){ "test", "-e", "in", NULL }, environ) && waitpid(pid, &st, 0) == pid && !st);
	// .. of a symlink is the real one's
	T(!unlink("in") && !chdir("..") && getcwd(c, sizeof c) && !strcmp(c + strlen(c) - 7, "/at.d/e") && !fchdir(here));
	T(!unlink("at.d/s") && !symlink("e/d", "at.d/s") && !chdir("at.d/s/..") && getcwd(c, sizeof c) && !strcmp(c + strlen(c) - 7, "/at.d/e"));
	// one that's gone
	T(!chdir("d") && !unlinkat(here, "at.d/e/d", AT_REMOVEDIR) && !getcwd(c, sizeof c) && errno == ENOENT && open("x", O_WRONLY | O_CREAT, 0644) == -1 && errno == ENOENT && !stat("/", &s) && !fchdir(here) && !rmdir("at.d/e") && !unlink("at.d/s"));
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_adddup2(&fa, d, 9);
	posix_spawn_file_actions_addfchdir(&fa, 9);
	T(!posix_spawnp(&pid, "test", &fa, NULL, (char *[]){ "test", "-e", "run", NULL }, environ) && waitpid(pid, &st, 0) == pid && !st && !stat("x", &s));
	posix_spawn_file_actions_addfchdir(&fa, 77);
	T(posix_spawnp(&pid, "test", &fa, NULL, (char *[]){ "test", NULL }, environ) == EBADF && !stat("x", &s));

	// a fifo: no writer is end of file, one that has written nothing is EAGAIN
	T(open("at.d/p", O_WRONLY | O_NONBLOCK) == -1 && errno == ENXIO);
	int r = open("at.d/p", O_RDONLY | O_NONBLOCK);
	T(r >= 0 && read(r, b, 9) == 0 && fcntl(r, F_GETFL) == (O_RDONLY | O_NONBLOCK));
	// but poll waits for the first writer
	struct pollfd pf = { r, POLLIN };
	T(!poll(&pf, 1, 0));
	int w = open("at.d/p", O_WRONLY | O_NONBLOCK);
	T(w >= 0 && read(r, b, 9) == -1 && errno == EAGAIN && write(w, "abc", 3) == 3 && read(r, b, 9) == 3);
	static char big[200000];
	ssize_t n = write(w, big, sizeof big);
	T(n >= 4096 && n < (ssize_t)sizeof big && write(w, big, 4096) == -1 && errno == EAGAIN);
	ssize_t all = 0, k;
	while ((k = read(r, big, sizeof big)) > 0) all += k;
	T(all == n && k == -1 && errno == EAGAIN);
	T(!fcntl(r, F_SETFL, 0) && fcntl(r, F_GETFL) == O_RDONLY && write(w, "x", 1) == 1 && read(r, b, 9) == 1);
	close(w);
	T(read(r, b, 9) == 0);
	T(poll(&pf, 1, 0) == 1 && pf.revents & POLLHUP);
	int r2 = open("at.d/p", O_RDONLY | O_NONBLOCK);
	T(!poll(&(struct pollfd){ r2, POLLIN }, 1, 0) && !close(r2));

	// O_NONBLOCK is the open file's, so a program we start has it too
	T(!(fcntl(p[0], F_GETFL) & O_NONBLOCK) && !fcntl(p[0], F_SETFL, O_NONBLOCK) && fcntl(p[0], F_GETFL) & O_NONBLOCK && !(fcntl(p[1], F_GETFL) & O_NONBLOCK));
	T(read(p[0], b, 9) == -1 && errno == EAGAIN && write(p[1], "abc", 3) == 3 && read(p[0], b, 9) == 3);
	posix_spawn_file_actions_destroy(&fa);
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_adddup2(&fa, p[0], 0);
	T(!posix_spawn(&pid, "./t", &fa, NULL, (char *[]){ "t", "n", NULL }, environ) && waitpid(pid, &st, 0) == pid && !st);
	// & that one turned it off
	T(!(fcntl(p[0], F_GETFL) & O_NONBLOCK));
	T(!fcntl(p[1], F_SETFL, O_NONBLOCK) && (n = write(p[1], big, sizeof big)) >= 4096 && n < (ssize_t)sizeof big && write(p[1], big, 4096) == -1 && errno == EAGAIN && write(p[1], big, 1) == -1);
	for (all = 0; all < n; all += k) if ((k = read(p[0], big, sizeof big)) <= 0) break;
	T(all == n && fcntl(dup(p[1]), F_GETFL) & O_NONBLOCK && !fcntl(fd, F_SETFL, O_NONBLOCK) && fcntl(fd, F_GETFL) & O_NONBLOCK && !fcntl(fd, F_SETFL, 0));

	// O_APPEND is too, & writes at a place still go there
	int ap = open("ap", O_RDWR | O_CREAT | O_TRUNC, 0644), a2 = dup(ap);
	T(write(ap, "abcdef", 6) == 6 && !lseek(ap, 0, SEEK_SET) && !(fcntl(ap, F_GETFL) & O_APPEND) && !fcntl(ap, F_SETFL, O_APPEND) && fcntl(ap, F_GETFL) == (O_RDWR | O_APPEND) && fcntl(a2, F_GETFL) == (O_RDWR | O_APPEND));
	T(write(a2, "gh", 2) == 2 && !lseek(ap, 0, SEEK_SET) && write(ap, "i", 1) == 1 && pwrite(ap, "B", 1, 1) == 1 && pread(ap, b, 20, 0) == 9 && !memcmp(b, "aBcdefghi", 9));
	posix_spawn_file_actions_destroy(&fa);
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_adddup2(&fa, ap, 1);
	lseek(ap, 0, SEEK_SET);
	T(!posix_spawnp(&pid, "echo", &fa, NULL, (char *[]){ "echo", "j", NULL }, environ) && waitpid(pid, &st, 0) == pid && !st && pread(ap, b, 20, 0) == 11 && b[0] == 'a' && b[9] == 'j');
	T(!fcntl(a2, F_SETFL, 0) && fcntl(ap, F_GETFL) == O_RDWR && !lseek(ap, 0, SEEK_SET) && write(ap, "A", 1) == 1 && pread(ap, b, 20, 0) == 11 && b[0] == 'A');
	T(!close(ap) && (ap = open("ap", O_WRONLY | O_APPEND)) >= 0 && fcntl(ap, F_GETFL) == (O_WRONLY | O_APPEND) && pwrite(ap, "Z", 1, 2) == 1 && !lseek(ap, 0, SEEK_SET) && !fcntl(ap, F_SETFL, O_NONBLOCK) && write(ap, "Y", 1) == 1 && pread(a2, b, 20, 0) == 11 && !memcmp(b, "YBZ", 3) && !close(ap) && !close(a2) && !unlink("ap"));

	// locks. Our own never clash
	T(!lock(fd, F_SETLK, F_WRLCK, 10, 10) && !lock(fd, F_SETLK, F_RDLCK, 0, 0) && !lock(fd, F_SETLK, F_WRLCK, 10, 10) && !strcmp(who(fd, F_GETLK, F_WRLCK, 0, 0), "2 0 0 0"));
	T(!run("0 0 10 1", NULL));
	T(!lock(fd, F_SETLK, F_UNLCK, 0, 12) && !run("1 12 8 1", NULL) && !lock(fd, F_SETLK, F_UNLCK, 12, 8) && !run("0 20 0 1", NULL));
	// from the end back
	T(write(fd, big, 100) == 100 && !lock(fd, F_SETLK, F_UNLCK, 0, 0) && !fcntl(fd, F_SETLK, &(struct flock){ F_WRLCK, SEEK_END, 0, -10 }) && !run("1 90 10 1", NULL));
	T(lseek(fd, 0, SEEK_CUR) == 100 && !fcntl(fd, F_SETLK, &(struct flock){ F_WRLCK, SEEK_CUR, -50, 5 }) && !run("1 50 5 1", NULL));
	// closing any fd of the file ends them all, a copy's too
	T(!close(dup(fd)) && !run("2 0 0 0", NULL) && !lock(fd, F_SETLK, F_WRLCK, 0, 0) && !run("1 0 0 1", NULL) && !close(open("x", O_RDONLY)) && !run("2 0 0 0", NULL));
	int ro = open("x", O_RDONLY);
	T(lock(ro, F_SETLK, F_WRLCK, 0, 0) == -1 && errno == EBADF && lock(99, F_SETLK, F_WRLCK, 0, 0) == -1 && errno == EBADF && lock(fd, F_SETLK, 9, 0, 0) == -1 && errno == EINVAL && lock(fd, F_SETLK, F_WRLCK, -1, 0) == -1 && errno == EINVAL && lock(p[0], F_SETLK, F_RDLCK, 0, 0) == -1 && errno == EINVAL);
	// an open file's own
	T(!lock(fd, F_OFD_SETLK, F_WRLCK, 0, 5) && lock(ro, F_OFD_SETLK, F_RDLCK, 0, 1) == -1 && errno == EAGAIN && !strcmp(who(ro, F_OFD_GETLK, F_RDLCK, 0, 0), "1 0 5 -1") && lock(fd, F_SETLK, F_WRLCK, 0, 1) == -1 && errno == EAGAIN);
	T(!close(dup(fd)) && lock(ro, F_OFD_SETLK, F_RDLCK, 0, 1) == -1 && !close(fd) && !lock(ro, F_OFD_SETLK, F_RDLCK, 0, 1) && !lock(ro, F_OFD_SETLK, F_UNLCK, 0, 0));

	// one waits for another, & a signal ends that
	fd = open("x", O_RDWR);
	T(!lock(fd, F_SETLK, F_WRLCK, 0, 0) && !posix_spawn(&pid, "./t", NULL, NULL, (char *[]){ "t", "w", NULL }, environ));
	struct timespec t = { 0, 100000000 };
	nanosleep(&t, NULL);
	T(!waitpid(pid, &st, WNOHANG) && !lock(fd, F_SETLK, F_UNLCK, 0, 0) && waitpid(pid, &st, 0) == pid && !st);
	struct sigaction a = { .sa_handler = handler };
	sigaction(SIGUSR1, &a, NULL);
	sigaction(SIGALRM, &a, NULL);
	T(!posix_spawn(&pid, "./t", NULL, NULL, (char *[]){ "t", "k", NULL }, environ));
	pause();
	alarm(1);
	T(lock(fd, F_SETLKW, F_RDLCK, 0, 0) == -1 && errno == EINTR && lock(fd, F_SETLK, F_RDLCK, 0, 0) == -1 && errno == EAGAIN);
	// & they go when it ends
	kill(pid, SIGKILL);
	T(waitpid(pid, &st, 0) == pid && !lock(fd, F_SETLK, F_WRLCK, 0, 0));

	// two that would wait for each other
	T(!lock(fd, F_SETLK, F_UNLCK, 0, 0) && !lock(fd, F_SETLK, F_WRLCK, 0, 1) && !posix_spawn(&pid, "./t", NULL, NULL, (char *[]){ "t", "d", NULL }, environ));
	pause();
	nanosleep(&t, NULL);
	T(lock(fd, F_SETLKW, F_WRLCK, 1, 1) == -1 && errno == EDEADLK && !lock(fd, F_SETLK, F_UNLCK, 0, 1) && !lock(fd, F_SETLKW, F_WRLCK, 1, 1) && waitpid(pid, &st, 0) == pid && !st && !lock(fd, F_SETLK, F_WRLCK, 0, 0));

	T(tcgetpgrp(fd) == -1 && errno == ENOTTY && tcsetwinsize(fd, &(struct winsize){ 1, 2 }) == -1 && errno == ENOTTY);
	puts(bad ? "bad" : "all right");
	// exec keeps them
	fflush(stdout);
	execl("/bin/sh", "sh", "-c", "./t '1 0 0 1'; :", NULL);
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' sh -c './t; :'
rm -r at.d x
