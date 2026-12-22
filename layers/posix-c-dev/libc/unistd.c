// Files & processes. The host can't make a copy of an fd, so dup is done here: each of our fds has the number
// of a host one, & some share it. A command we start gets a list of what its fds are
#include "wax.h"
#include <unistd.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/times.h>
#include <sys/time.h>
#include <dirent.h>
#include <stdio.h>

enum { MAXFD = 1024, SCAN = 64 };
static short host[MAXFD];           // the host's number & 1, 0 when closed
static unsigned char cloexec[MAXFD], append[MAXFD], mode[MAXFD], given[SCAN];
static int begun, dirfd;

// Finds which fds we were given. Dirs of the host's own come after those
static void begin(void) {
	int b[6];
	begun = 1;
	dirfd = -1;
	for (int i = 0; i < SCAN; i++) {
		if (__wasi_fd_fdstat_get(i, b)) continue;
		// the host gives type 1 for those that aren't its own dirs
		if (!__wasi_fd_prestat_get(i, b) && !b[0]) { if (dirfd < 0) dirfd = i; continue; }
		host[i] = i + 1;
		mode[i] = O_RDWR;
		given[i] = 1;
	}
}
int __cwd(void) { if (!begun) begin(); return dirfd; }
int __fd(int fd) {
	if (!begun) begin();
	return fd < 0 || fd >= MAXFD ? -1 : host[fd] - 1;
}
#define FD(h, fd) int h = __fd(fd); if (h < 0) { errno = EBADF; return -1; }

int __newfd(int h, int from, int fl) {
	if (!begun) begin();
	for (int i = from; i < MAXFD; i++)
		if (!host[i]) {
			host[i] = h + 1;
			cloexec[i] = (fl & O_CLOEXEC) != 0;
			append[i] = (fl & O_APPEND) != 0;
			mode[i] = fl & O_ACCMODE;
			return i;
		}
	errno = EMFILE;
	return -1;
}
int close(int fd) {
	FD(h, fd);
	host[fd] = 0;
	for (int i = 0; i < MAXFD; i++) if (host[i] == h + 1) return 0;
	return __ret(__wasi_fd_close(h));
}
int fcntl(int fd, int cmd, ...) {
	va_list ap;
	va_start(ap, cmd);
	int v = cmd == F_GETFD || cmd == F_GETFL ? 0 : va_arg(ap, int);
	FD(h, fd);
	switch (cmd) {
	case F_DUPFD: case F_DUPFD_CLOEXEC:
		if (v < 0 || v >= MAXFD) break;
		return __newfd(h, v, mode[fd] | (append[fd] ? O_APPEND : 0) | (cmd == F_DUPFD ? 0 : O_CLOEXEC));
	case F_GETFD: return cloexec[fd];
	case F_SETFD: cloexec[fd] = v & 1; return 0;
	case F_GETFL: return mode[fd] | (append[fd] ? O_APPEND : 0);
	case F_SETFL:
		// waxos always waits, so a program must know it can't be told not to
		if (v & O_NONBLOCK) { errno = ENOTSUP; return -1; }
		append[fd] = (v & O_APPEND) != 0;
		return 0;
	}
	errno = EINVAL;
	return -1;
}
int dup(int fd) { return fcntl(fd, F_DUPFD, 0); }
int dup2(int a, int b) {
	FD(h, a);
	if (b < 0 || b >= MAXFD) { errno = EBADF; return -1; }
	if (a == b) return b;
	if (host[b]) close(b);
	host[b] = h + 1;
	cloexec[b] = 0;
	append[b] = append[a];
	mode[b] = mode[a];
	return b;
}

#define PATH(p) p, strlen(p)
// the host takes "" to be the current dir
#define NONE(p) if (!*(p)) { errno = ENOENT; return -1; }
int open(const char *p, int fl, ...) {
	NONE(p);
	va_list ap;
	va_start(ap, fl);
	int m = fl & O_CREAT ? va_arg(ap, int) : 0, h;
	int of = (fl & O_CREAT ? 1 : 0) | (fl & O_DIRECTORY ? 2 : 0) | (fl & O_EXCL ? 4 : 0) | (fl & O_TRUNC ? 8 : 0);
	struct stat st;
	int new = fl & O_CREAT && (m & 0666) != 0666 && stat(p, &st);
	if (fl & O_NOFOLLOW && !lstat(p, &st) && S_ISLNK(st.st_mode)) { errno = ELOOP; return -1; }
	if (fl & O_ACCMODE && !stat(p, &st) && S_ISDIR(st.st_mode)) { errno = EISDIR; return -1; }
	long long rights = ((fl & O_ACCMODE) != O_WRONLY ? 2 : 0) | (fl & O_ACCMODE ? 64 : 0);
	int e = __wasi_path_open(__cwd(), 1, PATH(p), of, rights, 0, fl & O_APPEND ? 1 : 0, &h);
	if (e) return __ret(e);
	if (new) {
		int um = __wax_umask(0);
		__wax_umask(um);
		__wax_chmod(PATH(p), m & ~um & 07777);
	}
	int fd = __newfd(h, 0, fl);
	if (fd < 0) __wasi_fd_close(h);
	return fd;
}
int creat(const char *p, mode_t m) { return open(p, O_WRONLY | O_CREAT | O_TRUNC, m); }

ssize_t read(int fd, void *b, size_t n) {
	FD(h, fd);
	Iovec v = { b, n };
	int r;
	return __ret(__wasi_fd_read(h, &v, 1, &r)) ? -1 : r;
}
ssize_t write(int fd, const void *b, size_t n) {
	FD(h, fd);
	Iovec v = { b, n };
	int r;
	return __ret(__wasi_fd_write(h, &v, 1, &r)) ? -1 : r;
}
ssize_t pread(int fd, void *b, size_t n, off_t at) {
	FD(h, fd);
	Iovec v = { b, n };
	int r;
	return __ret(__wasi_fd_pread(h, &v, 1, at, &r)) ? -1 : r;
}
ssize_t pwrite(int fd, const void *b, size_t n, off_t at) {
	FD(h, fd);
	Iovec v = { b, n };
	int r;
	return __ret(__wasi_fd_pwrite(h, &v, 1, at, &r)) ? -1 : r;
}
off_t lseek(int fd, off_t off, int wh) {
	FD(h, fd);
	long long r;
	return __ret(__wasi_fd_seek(h, off, wh, &r)) ? -1 : r;
}
int fsync(int fd) { FD(h, fd); return __ret(__wasi_fd_sync(h)); }
int fdatasync(int fd) { return fsync(fd); }
int isatty(int fd) {
	FD(h, fd);
	char b[24];
	int e = __wasi_fd_fdstat_get(h, b);
	if (!e && b[0] == 2) return 1;
	errno = e ? e : ENOTTY;
	return 0;
}
int ftruncate(int fd, off_t n) { FD(h, fd); return __ret(__wasi_fd_filestat_set_size(h, n)); }
int truncate(const char *p, off_t n) {
	int fd = open(p, O_WRONLY);
	if (fd < 0) return -1;
	int r = ftruncate(fd, n), e = errno;
	close(fd);
	errno = e;
	return r;
}
int pipe(int *p) {
	int h[2];
	// before there are new fds, which it would take for given ones
	if (!begun) begin();
	if (__ret(__wax_pipe(h))) return -1;
	int a = __newfd(h[0], 0, O_RDONLY), b = a < 0 ? -1 : __newfd(h[1], 0, O_WRONLY);
	if (b < 0) {
		if (a >= 0) host[a] = 0;
		__wasi_fd_close(h[0]);
		__wasi_fd_close(h[1]);
		return -1;
	}
	p[0] = a;
	p[1] = b;
	return 0;
}

struct wstat { unsigned long long dev, ino; unsigned mode, nlink, uid, gid; unsigned long long size, at, mt, ct, blocks, rdev; };
static struct timespec ts(unsigned long long n) { return (struct timespec){ n / 1000000000, n % 1000000000 }; }
static int putstat(int e, const struct wstat *w, struct stat *s) {
	if (e) return __ret(e);
	*s = (struct stat){
		.st_dev = w->dev, .st_ino = w->ino, .st_mode = w->mode, .st_nlink = w->nlink, .st_uid = w->uid, .st_gid = w->gid, .st_rdev = w->rdev,
		.st_size = w->size, .st_atim = ts(w->at), .st_mtim = ts(w->mt), .st_ctim = ts(w->ct), .st_blksize = 4096, .st_blocks = w->blocks
	};
	return 0;
}
int stat(const char *restrict p, struct stat *restrict s) { NONE(p); struct wstat w; return putstat(__wax_stat(PATH(p), 1, &w), &w, s); }
int lstat(const char *restrict p, struct stat *restrict s) { NONE(p); struct wstat w; return putstat(__wax_stat(PATH(p), 0, &w), &w, s); }
int fstat(int fd, struct stat *s) { FD(h, fd); struct wstat w; return putstat(__wax_fstat(h, &w), &w, s); }
int access(const char *p, int m) {
	struct stat s;
	if (stat(p, &s)) return -1;
	// root may read & write all, but run only what someone may
	if (m & X_OK && S_ISREG(s.st_mode) && !(s.st_mode & 0111)) { errno = EACCES; return -1; }
	return 0;
}
int chmod(const char *p, mode_t m) { return __ret(__wax_chmod(PATH(p), m)); }
int chown(const char *p, uid_t u, gid_t g) { return __ret(__wax_chown(PATH(p), u, g, 1)); }
int lchown(const char *p, uid_t u, gid_t g) { return __ret(__wax_chown(PATH(p), u, g, 0)); }
mode_t umask(mode_t m) { return __wax_umask(m); }
int mkfifo(const char *p, mode_t m) { return __ret(__wax_mkfifo(PATH(p), m)); }
int mkdir(const char *p, mode_t m) {
	int e = __wasi_path_create_directory(__cwd(), PATH(p));
	if (e || (m & 0777) == 0777) return __ret(e);
	int um = __wax_umask(0);
	__wax_umask(um);
	return chmod(p, m & ~um);
}
int rmdir(const char *p) { return __ret(__wasi_path_remove_directory(__cwd(), PATH(p))); }
int unlink(const char *p) { return __ret(__wasi_path_unlink_file(__cwd(), PATH(p))); }
int remove(const char *p) {
	struct stat s;
	return !lstat(p, &s) && S_ISDIR(s.st_mode) ? rmdir(p) : unlink(p);
}
int rename(const char *a, const char *b) { return __ret(__wasi_path_rename(__cwd(), PATH(a), __cwd(), PATH(b))); }
int link(const char *a, const char *b) { return __ret(__wasi_path_link(__cwd(), 0, PATH(a), __cwd(), PATH(b))); }
int symlink(const char *a, const char *b) { return __ret(__wasi_path_symlink(PATH(a), __cwd(), PATH(b))); }
ssize_t readlink(const char *restrict p, char *restrict b, size_t n) {
	int r;
	return __ret(__wasi_path_readlink(__cwd(), PATH(p), b, n, &r)) ? -1 : r;
}
// Times as WASI has them: 1 set atime, 2 to now, 4 set mtime, 8 to now
static int times1(const struct timespec *t, long long *n) {
	int f = 0;
	if (!t) return 10;
	for (int i = 0; i < 2; i++) {
		if (t[i].tv_nsec == UTIME_OMIT) continue;
		f |= (t[i].tv_nsec == UTIME_NOW ? 2 : 1) << i * 2;
		n[i] = t[i].tv_sec * 1000000000 + t[i].tv_nsec;
	}
	return f;
}
int utimensat(int dir, const char *p, const struct timespec *t, int fl) {
	if (dir != AT_FDCWD && *p != '/') { errno = ENOSYS; return -1; }
	long long n[2] = {0};
	int f = times1(t, n);
	return __ret(__wasi_path_filestat_set_times(__cwd(), !(fl & AT_SYMLINK_NOFOLLOW), PATH(p), n[0], n[1], f));
}
int futimens(int fd, const struct timespec *t) {
	FD(h, fd);
	long long n[2] = {0};
	int f = times1(t, n);
	return __ret(__wasi_fd_filestat_set_times(h, n[0], n[1], f));
}

int chdir(const char *p) { NONE(p); return __ret(__wax_chdir(PATH(p))); }
char *getcwd(char *b, size_t n) {
	char t[4096];
	int r;
	if (__ret(__wax_getcwd(t, sizeof t, &r))) return NULL;
	if (!b) b = malloc(n = n ? n : (size_t)r + 1);
	if (!b) return NULL;
	if (n < (size_t)r + 1) { errno = ERANGE; return NULL; }
	memcpy(b, t, r);
	b[r] = 0;
	return b;
}
pid_t getpid(void) { return __wax_getpid(); }
pid_t getppid(void) { return __wax_getppid(); }
pid_t getpgrp(void) { return getpid(); }
// There is one session, & its first program leads it
pid_t getsid(pid_t p) { return p && kill(p, 0) ? -1 : 1; }
uid_t getuid(void) { return 0; }
uid_t geteuid(void) { return 0; }
gid_t getgid(void) { return 0; }
gid_t getegid(void) { return 0; }
pid_t fork(void) { errno = ENOSYS; return -1; }
int getentropy(void *b, size_t n) {
	if (n > 256) { errno = EINVAL; return -1; }
	return __ret(__wasi_random_get(b, n));
}
long sysconf(int n) {
	switch (n) {
	case _SC_ARG_MAX: return 131072;
	case _SC_CLK_TCK: return 100;
	case _SC_OPEN_MAX: return MAXFD;
	case _SC_PAGESIZE: return 65536;
	case _SC_NPROCESSORS_ONLN: return 1;
	case _SC_LINE_MAX: return 2048;
	case _SC_GETPW_R_SIZE_MAX: case _SC_GETGR_R_SIZE_MAX: return 1024;
	}
	errno = EINVAL;
	return -1;
}

// Processes

struct __action { int kind, fd, from, flags; mode_t mode; char *path; }; // kind: 0 close, 1 dup2, 2 open

// The words of v joined, each with its 0
static char *join(char *const *v, int *len) {
	int n = 0;
	for (int i = 0; v[i]; i++) n += strlen(v[i]) + 1;
	char *b = malloc(n + 1), *p = b;
	if (b) for (int i = 0; v[i]; i++) p = stpcpy(p, v[i]) + 1;
	*len = n;
	return b;
}

// Runs path, or with find a name looked for as the shell does. Gives an errno. With pid NULL it takes our place
static int run(pid_t *pid, const char *path, int find, const posix_spawn_file_actions_t *a, char *const *argv, char *const *env) {
	if (!begun) begin();
	char *full = NULL;
	struct stat st;
	if (strchr(path, '/') || !find) {
		// the host looks for a name with no / in /bin
		full = malloc(strlen(path) + 3);
		if (!full) return ENOMEM;
		sprintf(full, "%s%s", strchr(path, '/') ? "" : "./", path);
	} else {
		const char *p = getenv("PATH");
		if (!p) p = "/bin";
		size_t n = strlen(path);
		for (; !full; p++) {
			size_t k = strcspn(p, ":");
			char *t = malloc(k + n + 3);
			if (!t) return ENOMEM;
			sprintf(t, "%.*s/%s", (int)(k ? k : 1), k ? p : ".", path);
			if (!stat(t, &st) && S_ISREG(st.st_mode)) full = t;
			else free(t);
			p += k;
			if (!*p) break;
		}
		// the host's /bin may be elsewhere when it runs on Linux
		if (!full && !(full = strdup(path))) return ENOMEM;
	}
	if (strchr(full, '/') && strncmp(full, "/bin/", 5)) {
		int e = __wax_stat(full, strlen(full), 1, &(struct wstat){0});
		if (!e) e = stat(full, &st) ? errno : S_ISDIR(st.st_mode) || !(st.st_mode & 0111) ? EACCES : 0;
		if (e) { free(full); return e; }
	}
	// what the child's fds are, as host fds & 1
	static short kid[MAXFD];
	int opened[32], nopen = 0, err = 0;
	for (int i = 0; i < MAXFD; i++) kid[i] = cloexec[i] ? 0 : host[i];
	for (int i = 0; a && i < a->n && !err; i++) {
		struct __action *x = &a->a[i];
		if (x->fd < 0 || x->fd >= MAXFD) err = EBADF;
		else if (x->kind == 0) kid[x->fd] = 0;
		else if (x->kind == 1) {
			// one that closes on exec can still be copied
			int h = x->from < 0 || x->from >= MAXFD ? 0 : kid[x->from] ? kid[x->from] : host[x->from];
			if (!h) err = EBADF;
			kid[x->fd] = h;
		} else {
			int fd = nopen < 32 ? open(x->path, x->flags, x->mode) : -1;
			if (fd < 0) err = nopen < 32 ? errno : EMFILE;
			else { opened[nopen++] = fd; kid[x->fd] = host[fd]; }
		}
	}
	int *list = malloc(MAXFD * 2 * sizeof *list), n = 0;
	if (!list && !err) err = ENOMEM;
	for (int i = 0; i < MAXFD && !err; i++) {
		if (!kid[i] && !(i < SCAN && given[i])) continue;
		// one closed since the start is no longer given
		list[n * 2] = i;
		list[n++ * 2 + 1] = kid[i] - 1;
	}
	if (!err) {
		int al, el = -1;
		char *as, *es = NULL;
		char *no[] = { full, NULL };
		as = join(argv && argv[0] ? argv : no, &al);
		// the host runs the first word, so it has to be the path
		int skip = argv && argv[0] ? strlen(argv[0]) + 1 : al, fl = strlen(full) + 1;
		char *full1 = malloc(fl + al);
		if (env) es = join(env, &el);
		if (!as || !full1 || (env && !es)) err = ENOMEM;
		else {
			memcpy(full1, full, fl);
			memcpy(full1 + fl, as + skip, al - skip);
			if (pid) err = __wax_spawn(full1, fl + al - skip, es, el, list, n, pid);
			else err = __wax_exec(full1, fl + al - skip, es, el, list, n);
		}
		free(as);
		free(es);
		free(full1);
	}
	while (nopen) close(opened[--nopen]);
	free(list);
	free(full);
	return err;
}
int posix_spawn(pid_t *restrict pid, const char *restrict p, const posix_spawn_file_actions_t *a, const posix_spawnattr_t *restrict at, char *const *restrict argv, char *const *restrict env) {
	pid_t t;
	(void)at;
	return run(pid ? pid : &t, p, 0, a, argv, env);
}
int posix_spawnp(pid_t *restrict pid, const char *restrict p, const posix_spawn_file_actions_t *a, const posix_spawnattr_t *restrict at, char *const *restrict argv, char *const *restrict env) {
	pid_t t;
	(void)at;
	return run(pid ? pid : &t, p, 1, a, argv, env);
}
int posix_spawnattr_init(posix_spawnattr_t *a) { a->flags = 0; return 0; }
int posix_spawnattr_destroy(posix_spawnattr_t *a) { (void)a; return 0; }
int posix_spawn_file_actions_init(posix_spawn_file_actions_t *a) { *a = (posix_spawn_file_actions_t){0}; return 0; }
int posix_spawn_file_actions_destroy(posix_spawn_file_actions_t *a) {
	for (int i = 0; i < a->n; i++) free(a->a[i].path);
	free(a->a);
	return 0;
}
static int addaction(posix_spawn_file_actions_t *a, struct __action x) {
	if (x.fd < 0 || x.from < 0) return EBADF;
	if (a->n == a->cap) {
		int c = a->cap ? a->cap * 2 : 4;
		struct __action *n = realloc(a->a, c * sizeof *n);
		if (!n) return ENOMEM;
		a->a = n;
		a->cap = c;
	}
	a->a[a->n++] = x;
	return 0;
}
int posix_spawn_file_actions_addclose(posix_spawn_file_actions_t *a, int fd) { return addaction(a, (struct __action){ 0, fd }); }
int posix_spawn_file_actions_adddup2(posix_spawn_file_actions_t *a, int from, int fd) { return addaction(a, (struct __action){ 1, fd, from }); }
int posix_spawn_file_actions_addopen(posix_spawn_file_actions_t *restrict a, int fd, const char *restrict p, int fl, mode_t m) {
	char *s = strdup(p);
	if (!s) return ENOMEM;
	return addaction(a, (struct __action){ 2, fd, 0, fl, m, s });
}

extern char **environ;
static int exec(const char *p, int find, char *const *argv, char *const *env) {
	// what stdio holds is lost, as POSIX has it
	return __ret(run(NULL, p, find, NULL, argv, env));
}
int execve(const char *p, char *const *argv, char *const *env) { return exec(p, 0, argv, env); }
int execv(const char *p, char *const *argv) { return exec(p, 0, argv, environ); }
int execvp(const char *p, char *const *argv) { return exec(p, 1, argv, environ); }
static int execlist(const char *p, int find, const char *a, va_list ap) {
	char *v[256];
	int n = 0;
	for (; a && n < 255; a = va_arg(ap, char *)) v[n++] = (char *)a;
	if (a) { errno = E2BIG; return -1; }
	v[n] = NULL;
	return exec(p, find, v, environ);
}
int execl(const char *p, const char *a, ...) { va_list ap; va_start(ap, a); return execlist(p, 0, a, ap); }
int execlp(const char *p, const char *a, ...) { va_list ap; va_start(ap, a); return execlist(p, 1, a, ap); }

pid_t waitpid(pid_t pid, int *st, int fl) {
	int r[2];
	if (pid < -1 || pid == 0) pid = -1;
	if (__ret(__wax_wait(pid, fl & WNOHANG, r))) return -1;
	if (r[0] && st) *st = (r[1] & 255) << 8;
	return r[0];
}
pid_t wait(int *st) { return waitpid(-1, st, 0); }
// Only for programs that ended, as waitpid has no more than that
int waitid(idtype_t t, id_t id, siginfo_t *i, int fl) {
	int st;
	if (!(fl & WEXITED) || fl & ~(WEXITED | WNOHANG) || (t != P_ALL && (t != P_PID || id <= 0))) { errno = EINVAL; return -1; }
	pid_t p = waitpid(t == P_ALL ? -1 : id, &st, fl & WNOHANG);
	if (p < 0) return -1;
	*i = (siginfo_t){ 0 };
	if (p) { i->si_signo = SIGCHLD; i->si_code = CLD_EXITED; i->si_pid = p; i->si_status = WEXITSTATUS(st); }
	return 0;
}
clock_t times(struct tms *t) {
	unsigned long long v[4];
	if (__ret(__wax_times(v))) return -1;
	*t = (struct tms){ v[0] / 10000000, v[1] / 10000000, v[2] / 10000000, v[3] / 10000000 };
	return __now(1) / 10000000;
}

// Dirs

struct __dir { int fd; long long next; int at, len; struct dirent e; char b[8192]; };

DIR *opendir(const char *p) {
	int fd = open(p, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return NULL;
	DIR *d = malloc(sizeof *d);
	if (!d) { close(fd); return NULL; }
	d->fd = fd;
	d->next = d->at = d->len = 0;
	return d;
}
struct dirent *readdir(DIR *d) {
	// . & .. aren't in what the host gives
	if (d->next < 2) {
		d->e.d_ino = 1;
		d->e.d_type = 3;
		strcpy(d->e.d_name, d->next++ ? ".." : ".");
		return &d->e;
	}
	for (;;) {
		char *p = d->b + d->at;
		int left = d->len - d->at, n = left >= 24 ? *(int *)(p + 16) : 0;
		if (left >= 24 && left >= 24 + n) {
			d->next = *(long long *)p + 2;
			d->e.d_ino = *(unsigned long long *)(p + 8);
			d->e.d_type = p[20];
			if (n > 255) n = 255;
			memcpy(d->e.d_name, p + 24, n);
			d->e.d_name[n] = 0;
			d->at += 24 + *(int *)(p + 16);
			return &d->e;
		}
		// less than a full buffer was the last of it
		if (d->len && d->len < (int)sizeof d->b) return NULL;
		d->at = 0;
		int e = __wasi_fd_readdir(__fd(d->fd), d->b, sizeof d->b, d->next - 2, &d->len);
		if (e) { d->len = 0; errno = e; return NULL; }
		if (!d->len) return NULL;
	}
}
int closedir(DIR *d) {
	int r = close(d->fd);
	free(d);
	return r;
}
void rewinddir(DIR *d) { d->next = d->at = d->len = 0; }
