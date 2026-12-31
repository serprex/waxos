// Files & processes. The host can't make a copy of an fd, so dup is done here: each of our fds has the number
// of a host one, & some share it. A command we start gets a list of what its fds are
#include "wax.h"
#include <unistd.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <spawn.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/times.h>
#include <stdio.h>

// By number: what our fd of that number is, & of the host's fd of that number, how many of ours have it & where posix_getdents is in it.
// They're in pages made when they're first needed, which stay where they are
typedef struct {
	int host;                         // the host's number & 1, 0 when closed
	unsigned char cloexec, mode, given; // cloexec has FD_CLOFORK too
	int uses, at;
} Fd;
enum { PAGE = 256 };
// L_FDS is for these. Looking up one fd needs no lock, as a program can't use one that another thread may close
static Fd few[PAGE], *pages[OPEN_MAX / PAGE] = { few };
static int top;                     // one more than the highest fd there was
// Takes our locks off a file we close a copy of a fd for. Only there once we've locked something
static void (*unlock)(int h);
static int begun, dirfd;

static Fd *look(int n) {
	Fd *p = n < 0 || n >= OPEN_MAX ? NULL : pages[n / PAGE];
	return p ? p + n % PAGE : NULL;
}
static Fd *make(int n) {
	if (!pages[n / PAGE]) pages[n / PAGE] = calloc(PAGE, sizeof(Fd));
	return look(n);
}
// Gives 0 with errno set if there's no memory for it
static int set(int fd, int h, int fl) {
	Fd *f = make(fd), *of = make(h);
	if (!f || !of) return 0;
	if (!of->uses++) of->at = 0;
	f->host = h + 1;
	f->cloexec = (fl & O_CLOEXEC ? FD_CLOEXEC : 0) | (fl & O_CLOFORK ? FD_CLOFORK : 0);
	f->mode = fl & O_ACCMODE;
	if (fd >= top) top = fd + 1;
	return 1;
}
// Finds which fds we were given
static void begin(void) {
	int b[6];
	begun = 1;
	dirfd = -1;
	for (int i = 0, n = __wax_fds(); i < n; i++) {
		if (__wasi_fd_fdstat_get(i, b)) continue;
		// the host gives type 1 for those that aren't its own dirs
		if (!__wasi_fd_prestat_get(i, b) && !b[0]) { if (dirfd < 0) dirfd = i; continue; }
		if (set(i, i, O_RDWR)) look(i)->given = 1;
	}
}
int __cwd(void) { if (!begun) begin(); return dirfd; }
int __fd(int fd) {
	if (!begun) begin();
	Fd *f = look(fd);
	return f ? f->host - 1 : -1;
}
int *__dirat(int h) { return &look(h)->at; }
#define FD(h, fd) int h = __fd(fd); if (h < 0) { errno = EBADF; return -1; }

int __newfd(int h, int from, int fl) {
	if (!begun) begin();
	struct rlimit most;
	getrlimit(RLIMIT_NOFILE, &most);
	int i = from, end = most.rlim_cur;
	LOCK(L_FDS);
	while (i < end && __fd(i) >= 0) i++;
	if (i >= end) { errno = EMFILE; i = -1; }
	else if (!set(i, h, fl)) i = -1;
	UNLOCK(L_FDS);
	return i;
}
// Our fd has the host's h no more. Gives whether none has
static int unused(int h) { return !--look(h)->uses; }
static int drop(int h, int last) {
	if (last) return __ret(__wasi_fd_close(h));
	if (unlock) unlock(h);
	return 0;
}
int __close(int fd) {
	LOCK(L_FDS);
	int h = __fd(fd), last = 0;
	if (h >= 0) {
		look(fd)->host = 0;
		last = unused(h);
	}
	UNLOCK(L_FDS);
	if (h < 0) { errno = EBADF; return -1; }
	return drop(h, last);
}
int close(int fd) {
	if (__cancel) __cancel(1);
	return __close(fd);
}
int posix_close(int fd, int fl) {
	if (fl & ~POSIX_CLOSE_RESTART) { errno = EINVAL; return -1; }
	return close(fd);
}
static void unlock1(int h) {
	long long k[3] = { F_UNLCK };
	__wax_lock(h, 1, k);
}
int __lock(int fd, int h, int cmd, struct flock *l);
enum { OWNER = 0x10100 }; // OPT_OWNER in layers/os/sock.wa
int fcntl(int fd, int cmd, ...) {
	va_list ap;
	va_start(ap, cmd);
	int v = cmd == F_GETFD || cmd == F_GETFL || cmd == F_GETOWN ? 0 : va_arg(ap, int);
	FD(h, fd);
	short b[12];
	switch (cmd) {
	case F_DUPFD: case F_DUPFD_CLOEXEC: case F_DUPFD_CLOFORK:
		if (v < 0 || v >= OPEN_MAX) break;
		LOCK(L_FDS);
		h = __fd(fd);
		if (h < 0) errno = EBADF;
		else h = __newfd(h, v, look(fd)->mode | (cmd == F_DUPFD ? 0 : cmd == F_DUPFD_CLOEXEC ? O_CLOEXEC : O_CLOFORK));
		UNLOCK(L_FDS);
		return h;
	case F_GETFD: return look(fd)->cloexec;
	case F_SETFD: look(fd)->cloexec = v & (FD_CLOEXEC | FD_CLOFORK); return 0;
	case F_GETFL: return __ret(__wasi_fd_fdstat_get(h, b)) ? -1 : look(fd)->mode | (b[1] & 1 ? O_APPEND : 0) | (b[1] & 4 ? O_NONBLOCK : 0);
	case F_SETFL:
		return __ret(__wasi_fd_fdstat_set_flags(h, (v & O_APPEND ? 1 : 0) | (v & O_NONBLOCK ? 4 : 0)));
	case F_GETLK: case F_SETLK: case F_SETLKW: case F_OFD_GETLK: case F_OFD_SETLK: case F_OFD_SETLKW:;
		struct flock *l = (struct flock *)v;
		if (cmd != F_GETLK && cmd != F_OFD_GETLK && ((l->l_type == F_RDLCK && look(fd)->mode == O_WRONLY) || (l->l_type == F_WRLCK && look(fd)->mode == O_RDONLY))) { errno = EBADF; return -1; }
		unlock = unlock1;
		return __lock(fd, h, cmd, l);
	case F_SETOWN: case F_SETOWN_EX: case F_GETOWN: case F_GETOWN_EX:;
		struct f_owner_ex *o = (struct f_owner_ex *)v;
		int to = v, r[2];
		if (cmd == F_GETOWN || cmd == F_GETOWN_EX) {
			if (__ret(__wax_sockget(h, OWNER, r))) return -1;
			if (cmd == F_GETOWN) return *r;
			*o = (struct f_owner_ex){ *r < 0 ? F_OWNER_PGRP : F_OWNER_PID, *r < 0 ? -*r : *r };
			return 0;
		}
		if (cmd == F_SETOWN_EX) {
			if (o->pid < 0 || (o->type != F_OWNER_PID && o->type != F_OWNER_PGRP)) break;
			to = o->type == F_OWNER_PID ? o->pid : -o->pid;
		} else if (v == -1) break;
		return __ret(__wax_sockset(h, OWNER, to, 0));
	}
	errno = EINVAL;
	return -1;
}
int dup(int fd) { return fcntl(fd, F_DUPFD, 0); }
static int copy(int a, int b, int fl) {
	struct rlimit most;
	getrlimit(RLIMIT_NOFILE, &most);
	int end = most.rlim_cur;
	LOCK(L_FDS);
	int h = __fd(a), old = __fd(b), last = 0, ok = h >= 0 && b >= 0 && b < end, e = ok ? 0 : EBADF;
	if (ok && a != b) {
		if (set(b, h, fl | look(a)->mode)) last = old >= 0 && unused(old);
		else e = ENOMEM;
	}
	UNLOCK(L_FDS);
	if (e) { errno = e; return -1; }
	if (a != b && old >= 0) {
		e = errno;
		drop(old, last);
		errno = e;
	}
	return b;
}
int dup2(int a, int b) { return copy(a, b, 0); }
int dup3(int a, int b, int fl) {
	if (a == b || fl & ~(O_CLOEXEC | O_CLOFORK)) { errno = EINVAL; return -1; }
	return copy(a, b, fl);
}

#define PATH(p) p, strlen(p)
// The host's fd that p starts from, or -1 with errno set. The host would take "" to be the dir itself
static int from(int dir, const char *p) {
	int h = dir == AT_FDCWD || *p == '/' ? __cwd() : __fd(dir);
	if (!*p) errno = ENOENT;
	else if (h < 0) errno = EBADF;
	else return h;
	return -1;
}
#define FROM(h, dir, p) int h = from(dir, p); if (h < 0) return -1
#define NONE(p) if (!*(p)) { errno = ENOENT; return -1; }
// /dev/fd has the host's numbers. When p is one of our fds there, or a name for 0, 1, or 2, this gives the host's path to it, in b
static const char *hostfd(const char *p, char *b) {
	int n = 0, i = 8, k;
	if (strncmp(p, "/dev/", 5)) return p;
	if (!strcmp(p + 5, "stdin")) n = 0;
	else if (!strcmp(p + 5, "stdout")) n = 1;
	else if (!strcmp(p + 5, "stderr")) n = 2;
	else {
		if (strncmp(p + 5, "fd/", 3) || !p[8] || (p[8] == '0' && p[9])) return p;
		for (; p[i]; i++) {
			if (p[i] < '0' || p[i] > '9' || n >= OPEN_MAX) return p;
			n = n * 10 + p[i] - '0';
		}
	}
	n = __fd(n);
	strcpy(b, "/dev/fd/");
	// one that's closed leads nowhere
	if (n < 0) return strcpy(b + 8, "x"), b;
	for (i = 8, k = n; k > 9; k /= 10) i++;
	b[i + 1] = 0;
	for (; i > 7; n /= 10) b[i--] = '0' + n % 10;
	return b;
}
#define HOSTFD(p) char __b[16]; p = hostfd(p, __b)
static int openfrom(int dir, const char *p, int fl, mode_t m) {
	int h, e, acc = fl & O_ACCMODE, rd = acc != O_WRONLY, wr = acc == O_WRONLY || acc == O_RDWR;
	int of = (fl & O_CREAT ? 1 : 0) | (fl & O_DIRECTORY ? 2 : 0) | (fl & O_EXCL ? 4 : 0) | (fl & O_TRUNC ? 8 : 0) | (fl & O_NOCTTY ? 16 : 0);
	FROM(at, dir, p);
	char b[24];
	if (fl & O_NOFOLLOW && !__wasi_path_readlink(at, PATH(p), b, 1, &e)) { errno = ELOOP; return -1; }
	HOSTFD(p);
	POINT(e, 1, __wax_open(at, PATH(p), of, (rd ? 2 : 0) | (wr ? 64 : 0), (fl & O_APPEND ? 1 : 0) | (fl & O_NONBLOCK ? 4 : 0), m, &h));
	if (e) return __ret(e);
	// it opens a dir whatever it's for
	if (wr && !__wasi_fd_fdstat_get(h, b) && b[0] == 3) { __wasi_fd_close(h); errno = EISDIR; return -1; }
	int fd = __newfd(h, 0, fl);
	if (fd < 0) __wasi_fd_close(h);
	return fd;
}
#define MODE(fl) va_list ap; va_start(ap, fl); mode_t m = fl & O_CREAT ? va_arg(ap, mode_t) : 0
int open(const char *p, int fl, ...) { MODE(fl); return openfrom(AT_FDCWD, p, fl, m); }
int __open(const char *p, int fl) { WHOLE(int, openfrom(AT_FDCWD, p, fl, 0)); }
int openat(int dir, const char *p, int fl, ...) { MODE(fl); return openfrom(dir, p, fl, m); }
int creat(const char *p, mode_t m) { return open(p, O_WRONLY | O_CREAT | O_TRUNC, m); }

int __rw(int fd, const Iovec *v, int n, int *got, int out, int can) {
	int h = __fd(fd), e;
	if (h < 0 || look(fd)->mode == O_SEARCH) return EBADF;
	do {
		if (can && __cancel && __cancel(0)) return ECANCELED;
		e = out ? __wasi_fd_write(h, v, n, got) : __wasi_fd_read(h, v, n, got);
	} while (__came && __came(e, 1));
	return e;
}
ssize_t read(int fd, void *b, size_t n) {
	Iovec v = { b, n };
	int r;
	return __ret(__rw(fd, &v, 1, &r, 0, 1)) ? -1 : r;
}
ssize_t write(int fd, const void *b, size_t n) {
	Iovec v = { b, n };
	int r;
	return __ret(__rw(fd, &v, 1, &r, 1, 1)) ? -1 : r;
}
ssize_t pread(int fd, void *b, size_t n, off_t at) {
	FD(h, fd);
	Iovec v = { b, n };
	int r;
	int e;
	POINT(e, 1, __wasi_fd_pread(h, &v, 1, at, &r));
	return __ret(e) ? -1 : r;
}
ssize_t pwrite(int fd, const void *b, size_t n, off_t at) {
	FD(h, fd);
	Iovec v = { b, n };
	int r;
	int e;
	POINT(e, 1, __wasi_fd_pwrite(h, &v, 1, at, &r));
	return __ret(e) ? -1 : r;
}
int __isdir(int h) {
	char b[24];
	return !__wasi_fd_fdstat_get(h, b) && b[0] == 3;
}
off_t lseek(int fd, off_t off, int wh) {
	FD(h, fd);
	long long r;
	int e = __wasi_fd_seek(h, off, wh, &r);
	if (e && (wh == SEEK_SET || wh == SEEK_CUR) && __isdir(h)) {
		if (wh == SEEK_CUR) off += *__dirat(h);
		if (off < 0) e = EINVAL;
		else return *__dirat(h) = off;
	}
	return __ret(e) ? -1 : r;
}
int fsync(int fd) { FD(h, fd); int e; POINT(e, 1, __wasi_fd_sync(h)); return __ret(e); }
int fdatasync(int fd) { return fsync(fd); }
int isatty(int fd) {
	int h = __fd(fd);
	char b[24];
	if (h < 0) { errno = EBADF; return 0; }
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
	__close(fd);
	errno = e;
	return r;
}
int pipe2(int *p, int fl) {
	int h[2];
	if (fl & ~(O_CLOEXEC | O_CLOFORK | O_NONBLOCK)) { errno = EINVAL; return -1; }
	// before there are new fds, which it would take for given ones
	if (!begun) begin();
	if (__ret(__wax_pipe(h))) return -1;
	for (int i = 0; fl & O_NONBLOCK && i < 2; i++) __wasi_fd_fdstat_set_flags(h[i], 4);
	int a = __newfd(h[0], 0, fl | O_RDONLY), b = a < 0 ? -1 : __newfd(h[1], 0, fl | O_WRONLY);
	if (b < 0) {
		if (a < 0) __wasi_fd_close(h[0]);
		else __close(a);
		__wasi_fd_close(h[1]);
		return -1;
	}
	p[0] = a;
	p[1] = b;
	return 0;
}
int pipe(int *p) { return pipe2(p, 0); }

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
int stat(const char *restrict p, struct stat *restrict s) { HOSTFD(p); NONE(p); struct wstat w; return putstat(__wax_stat(PATH(p), 1, &w), &w, s); }
int lstat(const char *restrict p, struct stat *restrict s) { NONE(p); struct wstat w; return putstat(__wax_stat(PATH(p), 0, &w), &w, s); }
int fstat(int fd, struct stat *s) { FD(h, fd); struct wstat w; return putstat(__wax_fstat(h, &w), &w, s); }
int access(const char *p, int m) {
	struct stat s;
	if (stat(p, &s)) return -1;
	// root may read & write all, but run only what someone may
	if (m & X_OK && S_ISREG(s.st_mode) && !(s.st_mode & 0111)) { errno = EACCES; return -1; }
	return 0;
}
int chmod(const char *p, mode_t m) { HOSTFD(p); return __ret(__wax_chmod(PATH(p), m)); }
int fchmod(int fd, mode_t m) { FD(h, fd); return __ret(__wax_fdchmod(h, m)); }
int fchown(int fd, uid_t u, gid_t g) { FD(h, fd); return __ret(__wax_fdchown(h, u, g)); }
int chown(const char *p, uid_t u, gid_t g) { HOSTFD(p); return __ret(__wax_chown(PATH(p), u, g, 1)); }
int lchown(const char *p, uid_t u, gid_t g) { return __ret(__wax_chown(PATH(p), u, g, 0)); }
mode_t umask(mode_t m) { return __wax_umask(m); }
int mkfifo(const char *p, mode_t m) { return __ret(__wax_mkfifo(PATH(p), m)); }
int mkdirat(int dir, const char *p, mode_t m) {
	FROM(h, dir, p);
	return __ret(__wax_mkdir(h, PATH(p), m & (0777 | S_ISVTX)));
}
int mkdir(const char *p, mode_t m) { return mkdirat(AT_FDCWD, p, m); }
int unlinkat(int dir, const char *p, int fl) {
	if (fl & ~AT_REMOVEDIR) { errno = EINVAL; return -1; }
	FROM(h, dir, p);
	return __ret(fl ? __wasi_path_remove_directory(h, PATH(p)) : __wasi_path_unlink_file(h, PATH(p)));
}
int rmdir(const char *p) { return unlinkat(AT_FDCWD, p, AT_REMOVEDIR); }
int unlink(const char *p) { return unlinkat(AT_FDCWD, p, 0); }
int remove(const char *p) {
	struct stat s;
	return !lstat(p, &s) && S_ISDIR(s.st_mode) ? rmdir(p) : unlink(p);
}
int renameat(int d1, const char *a, int d2, const char *b) {
	FROM(h1, d1, a);
	FROM(h2, d2, b);
	return __ret(__wasi_path_rename(h1, PATH(a), h2, PATH(b)));
}
int rename(const char *a, const char *b) { return renameat(AT_FDCWD, a, AT_FDCWD, b); }
int linkat(int d1, const char *a, int d2, const char *b, int fl) {
	if (fl & ~AT_SYMLINK_FOLLOW) { errno = EINVAL; return -1; }
	FROM(h1, d1, a);
	FROM(h2, d2, b);
	return __ret(__wasi_path_link(h1, fl != 0, PATH(a), h2, PATH(b)));
}
int link(const char *a, const char *b) { return linkat(AT_FDCWD, a, AT_FDCWD, b, 0); }
int symlinkat(const char *a, int dir, const char *b) { FROM(h, dir, b); return __ret(__wasi_path_symlink(PATH(a), h, PATH(b))); }
int symlink(const char *a, const char *b) { return symlinkat(a, AT_FDCWD, b); }
ssize_t readlinkat(int dir, const char *restrict p, char *restrict b, size_t n) {
	int r;
	FROM(h, dir, p);
	return __ret(__wasi_path_readlink(h, PATH(p), b, n, &r)) ? -1 : r;
}
ssize_t readlink(const char *restrict p, char *restrict b, size_t n) { return readlinkat(AT_FDCWD, p, b, n); }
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
	if (fl & ~AT_SYMLINK_NOFOLLOW) { errno = EINVAL; return -1; }
	char d[16];
	FROM(h, dir, p);
	long long n[2] = {0};
	int f = times1(t, n);
	if (!fl) p = hostfd(p, d);
	return __ret(__wasi_path_filestat_set_times(h, !fl, PATH(p), n[0], n[1], f));
}
int futimens(int fd, const struct timespec *t) {
	FD(h, fd);
	long long n[2] = {0};
	int f = times1(t, n);
	return __ret(__wasi_fd_filestat_set_times(h, n[0], n[1], f));
}

int chdir(const char *p) { NONE(p); return __ret(__wax_chdir(PATH(p))); }
int fchdir(int fd) {
	char b[PATH_MAX];
	int n;
	FD(h, fd);
	return __ret(__wax_fdpath(h, b, sizeof b, &n)) ? -1 : __ret(__wax_chdir(b, n));
}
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
pid_t getpgrp(void) { return __wax_group(0); }
pid_t getpgid(pid_t p) { int g[3]; return __ret(p < 0 ? EINVAL : __wax_pgrp(p, g)) ? -1 : g[0]; }
pid_t getsid(pid_t p) { int g[3]; return __ret(p < 0 ? EINVAL : __wax_pgrp(p, g)) ? -1 : g[1]; }
int setpgid(pid_t p, pid_t g) {
	return __ret(p < 0 || g < 0 ? EINVAL : __wax_setpgid(p, g ? g : p ? p : getpid()));
}
pid_t setsid(void) { return __ret(__wax_setsid()) ? -1 : getpid(); }
uid_t getuid(void) { return 0; }
uid_t geteuid(void) { return 0; }
gid_t getgid(void) { return 0; }
gid_t getegid(void) { return 0; }
// A handler can call it too
pid_t _Fork(void) {
	int p, e = __wax_fork(&p);
	if (e) { errno = e == ENOTSUP ? ENOSYS : e; return -1; }
	if (!p) { __threads = 1; __forked(); }
	return p;
}
pid_t fork(void) {
	if (__atfork) __atfork(0);
	if (__attached) __attached(0);
	for (int i = 0; i < LOCKS; i++) LOCK(i);
	pid_t p = _Fork();
	for (int i = LOCKS; i--; ) UNLOCK(i);
	int e = errno;
	if (__attached) __attached(p ? 1 : 2);
	if (__atfork) __atfork(p ? 1 : 2);
	errno = e;
	return p;
}
int getentropy(void *b, size_t n) {
	if (n > 256) { errno = EINVAL; return -1; }
	return __ret(__wasi_random_get(b, n));
}
// & there's only root to be
static int root(int id) { return __ret(id ? EINVAL : 0); }
int setuid(uid_t u) { return root(u); }
int seteuid(uid_t u) { return root(u); }
int setgid(gid_t g) { return root(g); }
int setegid(gid_t g) { return root(g); }
int getgroups(int n, gid_t *g) {
	if (n < 0) { errno = EINVAL; return -1; }
	if (n) *g = 0;
	return 1;
}

// Processes

struct __action { int kind, fd, from, flags; mode_t mode; char *path; }; // kind: 0 close, 1 dup2, 2 open, 3 chdir, 4 fchdir

// The words of v joined, each with its 0
static char *join(char *const *v, int *len) {
	int n = 0;
	for (int i = 0; v[i]; i++) n += strlen(v[i]) + 1;
	char *b = malloc(n + 1), *p = b;
	if (b) for (int i = 0; v[i]; i++) p = stpcpy(p, v[i]) + 1;
	*len = n;
	return b;
}

// p for a program that starts in dir, or where we are when that's NULL. From malloc
static char *under(const char *dir, const char *p) {
	if (!dir || !*p || *p == '/') return strdup(p);
	char *b = malloc(strlen(dir) + strlen(p) + 2);
	return b ? strcat(strcat(strcpy(b, dir), "/"), p) : NULL;
}
static int statunder(const char *dir, const char *p, struct stat *st) {
	char *t = under(dir, p);
	int r = t ? stat(t, st) : -1;
	free(t);
	return r;
}
// Puts at full where path is, or with find a name looked for as the shell does. Gives an errno
static int locate(const char *dir, const char *path, int find, char **full) {
	struct stat st;
	if (strchr(path, '/') || !find) {
		// the host looks for a name with no / in /bin
		size_t n = strlen(path) + 3;
		*full = malloc(n);
		if (!*full) return ENOMEM;
		snprintf(*full, n, "%s%s", strchr(path, '/') ? "" : "./", path);
	} else {
		const char *p = getenv("PATH");
		if (!p) p = "/bin";
		size_t n = strlen(path);
		for (; !*full; p++) {
			size_t k = strcspn(p, ":");
			char *t = malloc(k + n + 3);
			if (!t) return ENOMEM;
			snprintf(t, k + n + 3, "%.*s/%s", (int)(k ? k : 1), k ? p : ".", path);
			if (!statunder(dir, t, &st) && S_ISREG(st.st_mode)) *full = t;
			else free(t);
			p += k;
			if (!*p) break;
		}
		// the host's /bin may be elsewhere when it runs on Linux
		if (!*full && !(*full = strdup(path))) return ENOMEM;
	}
	if (!strchr(*full, '/') || !strncmp(*full, "/bin/", 5)) return 0;
	return statunder(dir, *full, &st) ? errno : S_ISDIR(st.st_mode) || !(st.st_mode & 0111) ? EACCES : 0;
}
// Starts a program with what at says
static int start(const posix_spawnattr_t *at, const char *argv, int al, const char *env, int el, const int *list, int n, pid_t *pid) {
	int fl = at ? at->flags : 0, e;
	int group = fl & POSIX_SPAWN_SETSID ? -3 : !(fl & POSIX_SPAWN_SETPGROUP) ? 0 : at->group ? at->group : -1;
	sigset_t held, was;
	if (fl & POSIX_SPAWN_SETSIGDEF) __wax_hold(at->def, 2, &was);
	if (group) __wax_group(group);
	if (fl & POSIX_SPAWN_SETSIGMASK) __wax_hold(at->mask, 1, &held);
	e = __wax_spawn(argv, al, env, el, list, n, pid);
	if (fl & POSIX_SPAWN_SETSIGMASK) __wax_hold(held, 0, &was);
	if (group) __wax_group(0);
	if (fl & POSIX_SPAWN_SETSIGDEF) __wax_hold(0, 2, &was);
	return e;
}
// Whether the host would have sh run the file, as it's neither a program nor a script with #!
static int forsh(const char *dir, const char *p) {
	char b[4], *t = under(dir, p);
	// one in /dev/fd shares its place with that fd
	int fd = t ? open(t, O_RDONLY | O_NONBLOCK) : -1, n = fd < 0 ? -1 : pread(fd, b, 4, 0);
	if (fd >= 0) __close(fd);
	free(t);
	return n >= 0 && !(n >= 2 && !memcmp(b, "#!", 2)) && !(n == 4 && !memcmp(b, "\0asm", 4));
}
// Runs path, or with find a name the shell would find. Gives an errno. With pid NULL it takes our place.
// Other threads can't open or close fds meanwhile, & what's set for the program we start is only for that one
static int run(pid_t *pid, const char *path, int find, const posix_spawn_file_actions_t *a, const posix_spawnattr_t *at, char *const *argv, char *const *env) {
	if (!begun) begin();
	LOCK(L_FDS);
	// home is where it starts, when that isn't where we are
	char *full = NULL, *home = NULL;
	int homefd = -1;
	// exec only looks at the first
	int shut = pid ? FD_CLOEXEC | FD_CLOFORK : FD_CLOEXEC;
	// what the child's fds are, as host fds & 1
	int n = top;
	for (int i = 0; a && i < a->n; i++) if (a->a[i].fd >= n && a->a[i].fd < OPEN_MAX) n = a->a[i].fd + 1;
	int *kid = calloc(n + 1, sizeof *kid), *list = malloc((n + 1) * 2 * sizeof *list), pairs = 0;
	int mine[32], nopen = 0, err = kid && list ? 0 : ENOMEM;
	for (int i = 0; i < top && !err; i++) {
		Fd *f = look(i);
		kid[i] = f && !(f->cloexec & shut) ? f->host : 0;
	}
	for (int i = 0; a && i < a->n && !err; i++) {
		struct __action *x = &a->a[i];
		if (x->kind >= 3) {
			char b[PATH_MAX], *to = NULL;
			struct stat st;
			int k;
			if (x->kind == 3) to = under(home, x->path);
			else {
				err = x->fd < 0 || x->fd >= n || !kid[x->fd] ? EBADF : __wax_fdpath(kid[x->fd] - 1, b, sizeof b, &k);
				if (!err) to = strndup(b, k);
			}
			if (!err) err = !to ? ENOMEM : stat(to, &st) ? errno : S_ISDIR(st.st_mode) ? 0 : ENOTDIR;
			free(home);
			home = to;
		} else if (x->fd < 0 || x->fd >= n) err = EBADF;
		else if (x->kind == 0) kid[x->fd] = 0;
		else if (x->kind == 1) {
			// one that closes on exec can still be copied
			Fd *f = look(x->from);
			int h = !f || x->from >= n ? 0 : kid[x->from] ? kid[x->from] : f->cloexec & FD_CLOFORK & shut ? 0 : f->host;
			if (!h) err = EBADF;
			kid[x->fd] = h;
		} else {
			char *p = under(home, x->path);
			int fd = p && nopen < 32 ? open(p, x->flags, x->mode) : -1;
			if (fd < 0) err = !p ? ENOMEM : nopen < 32 ? errno : EMFILE;
			else { mine[nopen++] = fd; kid[x->fd] = look(fd)->host; }
			free(p);
		}
	}
	if (!err) err = locate(home, path, find, &full);
	// only the p functions go on with sh
	if (!err && !find && forsh(home, full)) err = ENOEXEC;
	if (!err && home && (homefd = open(home, O_RDONLY | O_DIRECTORY)) < 0) err = errno;
	if (!err && home) {
		list[0] = -1;
		list[1] = __fd(homefd);
		pairs = 1;
	}
	for (int i = 0; i < n && !err; i++) {
		if (!kid[i] && !(look(i) && look(i)->given)) continue;
		// one closed since the start is no longer given
		list[pairs * 2] = i;
		list[pairs++ * 2 + 1] = kid[i] - 1;
	}
	if (!err) {
		int al, el = -1;
		char *as, *es = NULL, b[16];
		char *no[] = { full, NULL };
		as = join(argv && argv[0] ? argv : no, &al);
		// the host runs the first word, so it has to be the path
		const char *hp = hostfd(full, b);
		int skip = argv && argv[0] ? strlen(argv[0]) + 1 : al, fl = strlen(hp) + 1;
		char *full1 = malloc(fl + al);
		if (env) es = join(env, &el);
		if (!as || !full1 || (env && !es)) err = ENOMEM;
		else {
			memcpy(full1, hp, fl);
			memcpy(full1 + fl, as + skip, al - skip);
			__wax_arg0(as, skip - 1);
			if (pid) err = start(at, full1, fl + al - skip, es, el, list, pairs, pid);
			else {
				if (__came) __came(0, 1);
				err = __wax_exec(full1, fl + al - skip, es, el, list, pairs);
			}
		}
		free(as);
		free(es);
		free(full1);
	}
	while (nopen) __close(mine[--nopen]);
	if (homefd >= 0) __close(homefd);
	free(kid);
	free(list);
	free(full);
	free(home);
	UNLOCK(L_FDS);
	return err;
}
int posix_spawn(pid_t *restrict pid, const char *restrict p, const posix_spawn_file_actions_t *a, const posix_spawnattr_t *restrict at, char *const *restrict argv, char *const *restrict env) {
	pid_t t;
	return run(pid ? pid : &t, p, 0, a, at, argv, env);
}
int posix_spawnp(pid_t *restrict pid, const char *restrict p, const posix_spawn_file_actions_t *a, const posix_spawnattr_t *restrict at, char *const *restrict argv, char *const *restrict env) {
	pid_t t;
	return run(pid ? pid : &t, p, 1, a, at, argv, env);
}
int posix_spawnattr_init(posix_spawnattr_t *a) { *a = (posix_spawnattr_t){0}; return 0; }
int posix_spawnattr_destroy(posix_spawnattr_t *a) { (void)a; return 0; }
int posix_spawnattr_setflags(posix_spawnattr_t *a, short f) {
	// ids are always root's. The rest needs priorities
	if (f & ~(POSIX_SPAWN_RESETIDS | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSID)) return EINVAL;
	a->flags = f;
	return 0;
}
int posix_spawnattr_getflags(const posix_spawnattr_t *restrict a, short *restrict f) { *f = a->flags; return 0; }
int posix_spawnattr_setpgroup(posix_spawnattr_t *a, pid_t g) { if (g < 0) return EINVAL; a->group = g; return 0; }
int posix_spawnattr_getpgroup(const posix_spawnattr_t *restrict a, pid_t *restrict g) { *g = a->group; return 0; }
int posix_spawnattr_setsigdefault(posix_spawnattr_t *restrict a, const sigset_t *restrict s) { a->def = *s; return 0; }
int posix_spawnattr_getsigdefault(const posix_spawnattr_t *restrict a, sigset_t *restrict s) { *s = a->def; return 0; }
int posix_spawnattr_setsigmask(posix_spawnattr_t *restrict a, const sigset_t *restrict s) { a->mask = *s; return 0; }
int posix_spawnattr_getsigmask(const posix_spawnattr_t *restrict a, sigset_t *restrict s) { *s = a->mask; return 0; }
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
int posix_spawn_file_actions_addchdir(posix_spawn_file_actions_t *restrict a, const char *restrict p) {
	char *s = strdup(p);
	if (!s) return ENOMEM;
	return addaction(a, (struct __action){ 3, .path = s });
}

int posix_spawn_file_actions_addfchdir(posix_spawn_file_actions_t *a, int fd) { return addaction(a, (struct __action){ 4, fd }); }

extern char **environ;
static int exec(const char *p, int find, char *const *argv, char *const *env) {
	if (__attached) __attached(3);
	// what stdio holds is lost, as POSIX has it
	int e = run(NULL, p, find, NULL, NULL, argv, env);
	if (__attached) __attached(4);
	return __ret(e);
}
int execve(const char *p, char *const *argv, char *const *env) { return exec(p, 0, argv, env); }
int execv(const char *p, char *const *argv) { return exec(p, 0, argv, environ); }
int execvp(const char *p, char *const *argv) { return exec(p, 1, argv, environ); }
int fexecve(int fd, char *const *argv, char *const *env) {
	char b[24];
	if (__fd(fd) < 0) { errno = EBADF; return -1; }
	snprintf(b, sizeof b, "/dev/fd/%d", fd);
	return exec(b, 0, argv, env);
}
static int execlist(const char *p, int find, int env, const char *a, va_list ap) {
	char *v[256];
	int n = 0;
	for (; a && n < 255; a = va_arg(ap, char *)) v[n++] = (char *)a;
	if (a) { errno = E2BIG; return -1; }
	v[n] = NULL;
	return exec(p, find, v, env ? va_arg(ap, char **) : environ);
}
int execl(const char *p, const char *a, ...) { va_list ap; va_start(ap, a); return execlist(p, 0, 0, a, ap); }
int execle(const char *p, const char *a, ...) { va_list ap; va_start(ap, a); return execlist(p, 0, 1, a, ap); }
int execlp(const char *p, const char *a, ...) { va_list ap; va_start(ap, a); return execlist(p, 1, 0, a, ap); }

// The host has the same numbers for how as we do, but for WEXITED: 4 has it put a third number at r, & 32 leaves out those
// that ended
static pid_t waitfor(pid_t pid, int *st, int how) {
	int r[3], e;
	POINT(e, 1, __wax_wait(pid, how | 4, r));
	if (__ret(e)) return -1;
	// r[2] is the signal that ended it, or less than 0 for one that stopped it or had it go on
	if (r[0] && st) *st = r[2] == -SIGCONT ? 0xffff : r[2] < 0 ? -r[2] << 8 | 127 : r[2] ? r[2] : (r[1] & 255) << 8;
	return r[0];
}
pid_t waitpid(pid_t pid, int *st, int fl) {
	if (fl & ~(WNOHANG | WUNTRACED | WCONTINUED)) { errno = EINVAL; return -1; }
	return waitfor(pid, st, fl);
}
pid_t wait(int *st) { return waitpid(-1, st, 0); }
int waitid(idtype_t t, id_t id, siginfo_t *i, int fl) {
	int st, what = WEXITED | WSTOPPED | WCONTINUED;
	if (!(fl & what) || fl & ~(what | WNOHANG | WNOWAIT) || (t != P_ALL && t != P_PID && t != P_PGID) || (t != P_ALL && (id < 0 || (!id && t == P_PID)))) { errno = EINVAL; return -1; }
	// group 1 is one waitpid can't tell from all
	if (t == P_PGID && id == 1 && getpgrp() == 1) id = 0;
	pid_t p = waitfor(t == P_ALL ? -1 : t == P_PID ? id : -id, &st, fl & WEXITED ? fl : fl | 32);
	if (p < 0) return -1;
	*i = (siginfo_t){ 0 };
	if (p) {
		*i = (siginfo_t){ .si_signo = SIGCHLD, .si_pid = p };
		if (WIFCONTINUED(st)) { i->si_code = CLD_CONTINUED; i->si_status = SIGCONT; }
		else if (WIFSTOPPED(st)) { i->si_code = CLD_STOPPED; i->si_status = WSTOPSIG(st); }
		else if (WIFSIGNALED(st)) { i->si_code = CLD_KILLED; i->si_status = WTERMSIG(st); }
		else { i->si_code = CLD_EXITED; i->si_status = WEXITSTATUS(st); }
	}
	return 0;
}
clock_t times(struct tms *t) {
	unsigned long long v[4];
	if (__ret(__wax_times(v))) return -1;
	*t = (struct tms){ v[0] / 10000000, v[1] / 10000000, v[2] / 10000000, v[3] / 10000000 };
	return __now(1) / 10000000;
}
