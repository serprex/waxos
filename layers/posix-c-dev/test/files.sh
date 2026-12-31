# O_NONBLOCK, paths from a dir's fd, reading dirs, & what spawn can set
cat >t.c <<'X'
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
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
static char big[100000];
static int mode(const char *p) { struct stat s; return lstat(p, &s) ? -1 : (int)(s.st_mode & 07777); }
static int noh(const struct dirent *e) { return e->d_name[0] != '.'; }

int main(void) {
	int fd[2], st;
	char b[300];
	struct stat s;
	umask(022);
	// other tests share the dir we start in
	mkdir("files.d", 0755);
	chdir("files.d");
	st = open("ta", O_RDWR | O_CREAT | O_TRUNC | O_APPEND, 0600);
	T(st >= 0 && write(st, "ab", 2) == 2 && !close(st) && (st = open("ta", O_WRONLY | O_TRUNC | O_APPEND)) >= 0 && !fstat(st, &s) && !s.st_size && !close(st) && !unlink("ta"));
	// /dev/fd has our numbers, not the host's
	T((fd[0] = open("dev", O_RDWR | O_CREAT, 0644)) > 2 && write(fd[0], "ab", 2) == 2 && !lseek(fd[0], 0, SEEK_SET));
	T((st = dup(0)) > 2 && dup2(fd[0], 0) == 0 && dup2(fd[0], 40) == 40 && !close(fd[0]));
	T(!stat("/dev/stdin", &s) && S_ISREG(s.st_mode) && s.st_size == 2 && !stat("/dev/fd/40", &s) && s.st_size == 2);
	T(stat("/dev/fd/41", &s) && errno == ENOENT && open("/dev/fd/41", O_RDONLY) < 0 && errno == ENOENT);
	T((fd[1] = open("/dev/stdin", O_RDONLY)) > 2 && read(fd[1], b, 1) == 1 && *b == 'a' && read(40, b, 1) == 1 && *b == 'b');
	T(!chmod("/dev/fd/40", 0600) && mode("dev") == 0600);
	T(!lstat("/dev/stdin", &s) && S_ISLNK(s.st_mode) && readlink("/dev/stdin", b, sizeof b) == 9 && !memcmp(b, "/dev/fd/0", 9));
	T(dup2(st, 0) == 0 && !close(st) && !close(40) && !close(fd[1]) && !unlink("dev"));

	T(!pipe2(fd, O_NONBLOCK | O_CLOEXEC) && fcntl(fd[0], F_GETFL) == (O_RDONLY | O_NONBLOCK) && fcntl(fd[1], F_GETFD) == FD_CLOEXEC);
	T(read(fd[0], b, 9) == -1 && errno == EAGAIN && write(fd[1], "abc", 3) == 3 && read(fd[0], b, 9) == 3);
	// it takes what fits, but a small one goes whole or not at all
	ssize_t n = write(fd[1], big, sizeof big);
	T(n >= PIPE_BUF && n < (ssize_t)sizeof big && write(fd[1], big, 1) == -1 && errno == EAGAIN);
	T(read(fd[0], big, 100) == 100 && write(fd[1], big, 101) == -1 && errno == EAGAIN && write(fd[1], big, 100) == 100);
	while (read(fd[0], big, sizeof big) > 0) ;
	T(errno == EAGAIN);
	// a dup shares it
	int d = dup(fd[0]);
	T(fcntl(d, F_GETFL) & O_NONBLOCK && !fcntl(d, F_SETFL, 0) && !(fcntl(fd[0], F_GETFL) & O_NONBLOCK) && !fcntl(fd[0], F_SETFL, O_NONBLOCK));
	close(fd[1]);
	T(read(d, b, 9) == 0);
	T(dup3(d, d, 0) == -1 && errno == EINVAL && dup3(d, 40, O_CLOEXEC) == 40 && fcntl(40, F_GETFD) == FD_CLOEXEC && dup3(d, 40, O_CLOFORK) == 40 && fcntl(40, F_GETFD) == FD_CLOFORK);
	T(pipe2(fd, O_APPEND) == -1 && errno == EINVAL && !posix_close(40, 0) && posix_close(40, 0) == -1 && errno == EBADF && posix_close(d, 99) == -1 && errno == EINVAL);
	// one that's made only to be read can't be changed
	int f = open("ro", O_RDONLY | O_CREAT, 0600);
	T(f >= 0 && ftruncate(f, 9) == -1 && errno == EINVAL && write(f, "a", 1) == -1 && errno == EBADF && !close(f) && !unlink("ro"));
	f = open("x", O_RDWR | O_CREAT | O_NONBLOCK, 0640);
	T(f >= 0 && write(f, big, sizeof big) == sizeof big && lseek(f, 0, SEEK_SET) == 0 && read(f, big, 10) == 10 && mode("x") == 0640);

	// a file is all data
	T(lseek(f, 5, SEEK_DATA) == 5 && lseek(f, 5, SEEK_HOLE) == sizeof big && lseek(f, 0, SEEK_CUR) == sizeof big && lseek(f, sizeof big, SEEK_DATA) == -1 && errno == ENXIO);
	errno = 0;
	T(lseek(f, sizeof big, SEEK_HOLE) == -1 && errno == ENXIO && lseek(f, 0, 9) == -1 && errno == EINVAL && lseek(f, 0, SEEK_CUR) == sizeof big);
	struct stat sb;
	T(!fstat(f, &sb) && !S_TYPEISMQ(&sb) && !S_TYPEISSEM(&sb) && !S_TYPEISSHM(&sb));

	// modes & what open won't do
	T((f = open("run", O_WRONLY | O_CREAT, 0755)) >= 0 && mode("run") == 0755 && (f = creat("run", 0600)) >= 0 && mode("run") == 0755);
	T(open("new/", O_WRONLY | O_CREAT, 0600) == -1 && errno == ENOTDIR && mkfifo("new/", 0600) == -1 && errno == ENOTDIR && symlink("run", "new/") == -1 && errno == ENOTDIR);
	T(link("run", "new/") == -1 && errno == ENOTDIR && open("run/", O_WRONLY | O_CREAT, 0600) == -1 && errno == ENOTDIR && access("new", F_OK) && !mkdir("new/", 0700) && !rmdir("new/"));
	T(!isatty(99) && errno == EBADF && !isatty(f) && errno == ENOTTY);
	// what's named with a / after it has to be a dir
	T(!close(creat("reg", 0600)) && unlink("reg/") == -1 && errno == ENOTDIR && rmdir("reg/") == -1 && errno == ENOTDIR);
	T(rename("reg/", "new") == -1 && errno == ENOTDIR && rename("reg", "new/") == -1 && errno == ENOTDIR && rename("reg", "reg/") == -1 && errno == ENOTDIR);
	T(!access("reg", F_OK) && access("new", F_OK) && !unlink("reg") && unlink("reg/") == -1 && errno == ENOENT);
	T(!mkdir("dir1", 0700) && !symlink("dir1", "ld") && unlink("ld/") == -1 && !access("ld", F_OK) && !unlink("ld"));
	T(unlink("dir1/") == -1 && !rename("dir1/", "dir2//") && !access("dir2", F_OK) && access("dir1", F_OK) && !rmdir("dir2/"));
	T(!mkdir("d", 0700) && mode("d") == 0700 && open("d", O_WRONLY) == -1 && errno == EISDIR && open("", O_RDONLY) == -1 && errno == ENOENT);
	umask(077);
	T((f = open("priv", O_WRONLY | O_CREAT, 0666)) >= 0 && mode("priv") == 0600 && umask(022) == 077);

	T((f = open("d", O_RDONLY)) >= 0 && read(f, b, 9) == -1 && errno == EISDIR && pread(f, b, 9, 0) == -1 && errno == EISDIR && !close(f));
	int dir = open("d", O_SEARCH | O_DIRECTORY);
	T(dir >= 0 && read(dir, b, 9) == -1 && errno == EBADF);
	T((f = openat(dir, "f", O_RDWR | O_CREAT | O_EXCL, 0600)) >= 0 && write(f, "hey", 3) == 3 && !stat("d/f", &s) && s.st_size == 3 && mode("d/f") == 0600 && !close(f));
	T(openat(dir, "f", O_CREAT | O_EXCL, 0600) == -1 && errno == EEXIST && openat(dir, "no", O_RDONLY) == -1 && errno == ENOENT);
	T(openat(99, "f", O_RDONLY) == -1 && errno == EBADF && openat(0, "f", O_RDONLY) == -1 && errno == ENOTDIR && openat(dir, "", O_RDONLY) == -1 && errno == ENOENT);
	T(getcwd(b, 200) && strcat(b, "/x") && (f = openat(99, b, O_RDONLY)) >= 0 && !close(f) && (f = openat(AT_FDCWD, "x", O_RDONLY)) >= 0 && !close(f));
	T(!mkdirat(dir, "sub", 0711) && mode("d/sub") == 0711 && !renameat(dir, "f", AT_FDCWD, "g") && !stat("g", &s) && !linkat(AT_FDCWD, "g", dir, "h", 0) && !stat("g", &s) && s.st_nlink == 2);
	T(!symlinkat("h", dir, "l") && readlinkat(dir, "l", b, 99) == 1 && *b == 'h' && openat(dir, "l", O_RDONLY | O_NOFOLLOW) == -1 && errno == ELOOP);
	T(!linkat(dir, "l", dir, "l2", 0) && !lstat("d/l2", &s) && S_ISLNK(s.st_mode) && !linkat(dir, "l", dir, "l3", AT_SYMLINK_FOLLOW) && !lstat("d/l3", &s) && S_ISREG(s.st_mode));
	T(!utimensat(dir, "h", (struct timespec[]){ { 5 }, { 7, 9 } }, 0) && !stat("g", &s) && s.st_atim.tv_sec == 5 && s.st_mtim.tv_sec == 7 && s.st_mtim.tv_nsec == 9);
	T(unlinkat(dir, "sub", 0) == -1 && !unlinkat(dir, "sub", AT_REMOVEDIR) && !unlinkat(dir, "l2", 0) && !unlinkat(dir, "l3", 0) && unlinkat(dir, "l", 1) == -1 && errno == EINVAL);

	// d has h & l
	mkfifo("d/p", 0600);
	mkdir("d/.e", 0755);
	struct dirent **v, *e;
	T(scandir("d", &v, noh, alphasort) == 3 && !strcmp(v[0]->d_name, "h") && v[0]->d_type == DT_REG && v[1]->d_type == DT_LNK && v[2]->d_type == DT_FIFO && v[0]->d_ino);
	T(scandir("d", &v, NULL, NULL) == 6 && scandir("no", &v, NULL, NULL) == -1 && errno == ENOENT);
	dir = open("d", O_RDONLY);
	DIR *o = fdopendir(dir);
	int k = 0;
	T(o && dirfd(o) == dir);
	while ((e = readdir(o))) k++;
	rewinddir(o);
	struct dirent one;
	for (k = 0; !readdir_r(o, &one, &e) && e == &one && *one.d_name; k++) ;
	T(k == 6 && !e);
	rewinddir(o);
	k = 6;
	T(k == 6 && (e = readdir(o)) && e->d_type == DT_DIR && !closedir(o) && fcntl(dir, F_GETFD) == -1);
	T(!fdopendir(f = open("x", O_RDONLY)) && errno == ENOTDIR && !fdopendir(99) && errno == EBADF);

	// each call goes on from the last, & lseek goes back
	dir = open("d", O_RDONLY);
	_Alignas(8) char ents[48];
	for (int round = 0; round < 2; round++) {
		char all[100] = "";
		k = 0;
		while ((n = posix_getdents(dir, ents, sizeof ents, 0)) > 0)
			for (ssize_t at = 0; at < n; k++) {
				struct posix_dent *p = (struct posix_dent *)(ents + at);
				strcat(all, p->d_name);
				at += p->d_reclen;
			}
		T(!n && k == 6 && !strcmp(all, "....ehlp") && !lseek(dir, 0, SEEK_SET));
	}
	T(posix_getdents(dir, ents, 8, 0) == -1 && errno == EINVAL && posix_getdents(f, ents, 48, 0) == -1 && errno == ENOTDIR);

	// spawn goes to a dir, & opens & looks for the program from there
	pid_t p;
	posix_spawn_file_actions_t fa;
	posix_spawn_file_actions_init(&fa);
	T(!posix_spawn_file_actions_addchdir(&fa, "d") && !posix_spawn_file_actions_addopen(&fa, 1, "out", O_WRONLY | O_CREAT, 0644));
	T(!posix_spawnp(&p, "sh", &fa, NULL, (char *[]){ "sh", "-c", "pwd", NULL }, environ) && waitpid(p, &st, 0) == p && !st);
	FILE *in = fopen("d/out", "r");
	T(in && fgets(b, 300, in) && !strcmp(b + strlen(b) - 3, "/d\n") && !stat("x", &s));
	posix_spawn_file_actions_addchdir(&fa, "nosuch");
	T(posix_spawnp(&p, "sh", &fa, NULL, (char *[]){ "sh", NULL }, environ) == ENOENT && !stat("x", &s));

	// a file isn't a terminal
	struct termios t;
	struct winsize w;
	T(tcgetattr(f, &t) == -1 && errno == ENOTTY && tcgetwinsize(f, &w) == -1 && errno == ENOTTY && tcdrain(f) == -1 && errno == ENOTTY && tcgetattr(99, &t) == -1 && errno == EBADF);
	T(!cfsetospeed(&t, B9600) && cfgetospeed(&t) == B9600 && cfsetispeed(&t, 9999) == -1 && errno == EINVAL);
	T(!ttyname(f) && errno == ENOTTY && ttyname_r(f, b, 99) == ENOTTY && !strcmp(ctermid(NULL), "/dev/tty"));

	puts(bad ? "bad" : "all right");
	fflush(stdout);
	execle("/bin/sh", "sh", "-c", "echo $V $HOME", NULL, (char *[]){ "V=only", NULL });
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\nonly\n' ./t </dev/null
rm -r files.d
