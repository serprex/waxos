#include "wax.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <spawn.h>
#include <signal.h>
#include <sys/wait.h>
#include <time.h>

enum { R = 1, W = 2, APP = 4, EOFF = 8, ERR = 16, OWN = 32, MINE = 64 };
enum { BACK = 8 }; // room in front of what's read, for ungetc

struct __file {
	Lock lock;
	int fd, flags, mode;
	char *buf;
	int size;
	char *p, *end;  // reading: what's left. Writing: p is where the next byte goes
	int writing;
	pid_t pid;      // of popen's command
	const Io *io;   // what it is when it has no fd, & what that gets
	void *x;
	FILE *next;
	int pass;       // the last flushfiles that was done with it
};
// The rest of a function, that gives what call does with f locked. Static functions here want it locked already
#define WITH(f, T, call) do { \
	if (!__take) return call; \
	__take(&(f)->lock, 1); \
	T r = call; \
	__give(&(f)->lock); \
	return r; \
} while (0)

static char ib[BACK + BUFSIZ], ob[BACK + BUFSIZ], eb[BACK + 1];
static FILE in = { {0}, 0, R, _IOFBF, ib, BUFSIZ }, o = { {0}, 1, W, -1, ob, BUFSIZ }, e = { {0}, 2, W, _IONBF, eb, 1 };
FILE *const stdin = &in, *const stdout = &o, *const stderr = &e;
static FILE *files;

static ssize_t get(FILE *f, char *b, size_t n) { return f->io ? f->io->read(f->x, b, n) : read(f->fd, b, n); }
static ssize_t put(FILE *f, const char *b, size_t n) { return f->io ? f->io->write(f->x, b, n) : write(f->fd, b, n); }
static off_t seek(FILE *f, off_t off, int wh) { return f->io ? f->io->seek(f->x, off, wh) : lseek(f->fd, off, wh); }
static int shut(FILE *f) {
	if (!f->io) return __close(f->fd);
	f->io->close(f->x);
	f->io = NULL;
	return 0;
}

static int flush1(FILE *f) {
	if (!f->writing) return 0;
	char *p = f->buf + BACK;
	int r = 0;
	while (p < f->p) {
		ssize_t n = put(f, p, f->p - p);
		if (n < 0) { f->flags |= ERR; r = EOF; break; }
		p += n;
	}
	f->p = f->buf + BACK;
	return r;
}
// Flushes those there are now, but not stdin & stderr. The list isn't locked while it waits, so it starts over after each
static int flushfiles(void) {
	static int passes;
	int r = 0;
	TAKE(&o.lock);
	r = flush1(&o);
	GIVE(&o.lock);
	LOCK(L_FILES);
	int pass = ++passes;
	for (FILE *f = files; f; ) {
		if (f->pass - pass >= 0 || !f->writing) { f = f->next; continue; }
		int got = !__take || __take(&f->lock, 0);
		if (got && !f->writing) { GIVE(&f->lock); continue; }
		// while it's locked it isn't closed
		UNLOCK(L_FILES);
		if (got) {
			r |= flush1(f);
			f->pass = pass;
			GIVE(&f->lock);
		} else nanosleep(&(struct timespec){ 0, 1000000 }, NULL);
		LOCK(L_FILES);
		f = files;
	}
	UNLOCK(L_FILES);
	return r;
}
static void flushall(void) {
	flushfiles();
	// what wasn't read is left for others
	if (in.p && in.p < in.end) lseek(0, in.p - in.end, SEEK_CUR);
}
// Drops what was read ahead, so the fd is where the program thinks it is
static int sync1(FILE *f) {
	if (f->writing) return flush1(f);
	if (f->p && f->p < f->end) seek(f, f->p - f->end, SEEK_CUR);
	f->p = f->end = NULL;
	return 0;
}
int fflush(FILE *f) {
	if (!f) return flushfiles();
	WITH(f, int, sync1(f));
}

static int ready(FILE *f) {
	__flushall = flushall;
	if (!f->buf) {
		f->buf = malloc(BACK + BUFSIZ);
		if (!f->buf) return -1;
		f->size = BUFSIZ;
		f->flags |= MINE;
	}
	return 0;
}
static int towrite(FILE *f) {
	if (!(f->flags & W)) { errno = EBADF; f->flags |= ERR; return -1; }
	if (f->mode < 0) f->mode = isatty(f->fd) ? _IOLBF : _IOFBF;
	if (f->writing) return 0;
	if (ready(f)) return -1;
	sync1(f);
	f->writing = 1;
	f->p = f->buf + BACK;
	return 0;
}
static int refill(FILE *f) {
	if (!(f->flags & R)) { errno = EBADF; f->flags |= ERR; return EOF; }
	if (f->writing) { flush1(f); f->writing = 0; }
	if (f->flags & EOFF) return EOF;
	if (ready(f)) return EOF;
	// a prompt should be seen before we wait
	if (f == stdin && o.writing && o.mode == _IOLBF && (!__take || __take(&o.lock, 0))) {
		flush1(stdout);
		GIVE(&o.lock);
	}
	ssize_t n = get(f, f->buf + BACK, f->mode == _IONBF ? 1 : f->size);
	f->p = f->buf + BACK;
	f->end = f->p + (n > 0 ? n : 0);
	if (n > 0) return 0;
	f->flags |= n ? ERR : EOFF;
	return EOF;
}

int getc_unlocked(FILE *f) {
	if (f->writing || f->p == f->end)
		if (refill(f)) return EOF;
	return (unsigned char)*f->p++;
}
static int unget(int c, FILE *f) {
	if (c == EOF || !(f->flags & R)) return EOF;
	if (f->writing) { flush1(f); f->writing = 0; f->p = f->end = NULL; }
	if (ready(f)) return EOF;
	if (!f->p) f->p = f->end = f->buf + BACK;
	if (f->p == f->buf) return EOF;
	*--f->p = c;
	f->flags &= ~EOFF;
	return (unsigned char)c;
}
int ungetc(int c, FILE *f) { WITH(f, int, unget(c, f)); }
static size_t write1(const void *p, size_t w, size_t n, FILE *f) {
	const char *s = p;
	size_t all = w * n, left = all;
	if (!all) return 0;
	if (towrite(f)) return 0;
	char *end = f->buf + BACK + f->size;
	while (left) {
		// much at once skips the buffer
		if (f->p == f->buf + BACK && left >= (size_t)f->size) {
			ssize_t r = put(f, s, left);
			if (r < 0) { f->flags |= ERR; return (all - left) / w; }
			s += r;
			left -= r;
			continue;
		}
		size_t k = end - f->p;
		if (k > left) k = left;
		memcpy(f->p, s, k);
		f->p += k;
		s += k;
		left -= k;
		if (f->p == end && flush1(f)) return (all - left) / w;
	}
	if (f->mode == _IONBF || (f->mode == _IOLBF && memchr(p, '\n', all)))
		if (flush1(f)) return 0;
	return n;
}
size_t fwrite(const void *restrict p, size_t w, size_t n, FILE *restrict f) { WITH(f, size_t, write1(p, w, n, f)); }
int putc_unlocked(int c, FILE *f) {
	char b = c;
	if (f->writing && f->mode == _IOFBF && f->p < f->buf + BACK + f->size - 1) { *f->p++ = b; return (unsigned char)b; }
	return write1(&b, 1, 1, f) ? (unsigned char)b : EOF;
}
int fputs(const char *restrict s, FILE *restrict f) {
	size_t n = strlen(s);
	return fwrite(s, 1, n, f) == n ? 0 : EOF;
}
static int putline(const char *s) {
	size_t n = strlen(s);
	return write1(s, 1, n, &o) != n || putc_unlocked('\n', &o) < 0 ? EOF : 0;
}
int puts(const char *s) { WITH(&o, int, putline(s)); }
static size_t read1(void *p, size_t w, size_t n, FILE *f) {
	char *s = p;
	size_t all = w * n, left = all;
	if (!all) return 0;
	while (left) {
		if (f->writing || f->p == f->end) {
			if (!f->writing && left >= BUFSIZ && f->flags & R && !(f->flags & EOFF)) {
				__flushall = flushall;
				ssize_t r = get(f, s, left);
				if (r <= 0) { f->flags |= r ? ERR : EOFF; break; }
				s += r;
				left -= r;
				continue;
			}
			if (refill(f)) break;
		}
		size_t k = f->end - f->p;
		if (k > left) k = left;
		memcpy(s, f->p, k);
		f->p += k;
		s += k;
		left -= k;
	}
	return (all - left) / w;
}
size_t fread(void *restrict p, size_t w, size_t n, FILE *restrict f) { WITH(f, size_t, read1(p, w, n, f)); }
static char *gets1(char *s, int n, FILE *f) {
	char *p = s;
	while (n > 1) {
		if (f->writing || f->p == f->end) if (refill(f)) { if (f->flags & ERR) return NULL; break; }
		size_t k = f->end - f->p;
		if (k > (size_t)n - 1) k = n - 1;
		char *nl = memchr(f->p, '\n', k);
		if (nl) k = nl + 1 - f->p;
		memcpy(p, f->p, k);
		p += k;
		f->p += k;
		n -= k;
		if (nl) break;
	}
	if (p == s && n > 1) return NULL;
	*p = 0;
	return s;
}
char *fgets(char *restrict s, int n, FILE *restrict f) { WITH(f, char *, gets1(s, n, f)); }
static ssize_t delim1(char **s, size_t *cap, int d, FILE *f) {
	size_t n = 0;
	if (!*s) *cap = 0;
	for (;;) {
		if (f->writing || f->p == f->end) if (refill(f)) { if (!n || f->flags & ERR) return -1; break; }
		size_t k = f->end - f->p;
		char *e = memchr(f->p, d, k);
		if (e) k = e + 1 - f->p;
		if (n + k + 1 > *cap) {
			size_t c = (n + k + 1) * 2;
			char *q = realloc(*s, c < 120 ? 120 : c);
			if (!q) { f->flags |= ERR; return -1; }
			*s = q;
			*cap = c < 120 ? 120 : c;
		}
		memcpy(*s + n, f->p, k);
		n += k;
		f->p += k;
		if (e) break;
	}
	(*s)[n] = 0;
	return n;
}
ssize_t getdelim(char **restrict s, size_t *restrict n, int d, FILE *restrict f) { WITH(f, ssize_t, delim1(s, n, d, f)); }
ssize_t getline(char **restrict s, size_t *restrict n, FILE *restrict f) { return getdelim(s, n, '\n', f); }
int fgetc(FILE *f) { WITH(f, int, getc_unlocked(f)); }
int getc(FILE *f) { WITH(f, int, getc_unlocked(f)); }
int getchar(void) { WITH(&in, int, getc_unlocked(&in)); }
int fputc(int c, FILE *f) { WITH(f, int, putc_unlocked(c, f)); }
int putc(int c, FILE *f) { WITH(f, int, putc_unlocked(c, f)); }
int putchar(int c) { WITH(&o, int, putc_unlocked(c, &o)); }
int getchar_unlocked(void) { return getc_unlocked(&in); }
int putchar_unlocked(int c) { return putc_unlocked(c, &o); }

static int modeof(const char *m, int *fl) {
	int plus = strchr(m, '+') != NULL, of;
	if (*m == 'r') { of = plus ? O_RDWR : O_RDONLY; *fl = plus ? R | W : R; }
	else if (*m == 'w' || *m == 'a') {
		of = (plus ? O_RDWR : O_WRONLY) | O_CREAT | (*m == 'w' ? O_TRUNC : O_APPEND);
		*fl = (plus ? R | W : W) | (*m == 'a' ? APP : 0);
	} else { errno = EINVAL; return -1; }
	if (strchr(m, 'x')) of |= O_EXCL;
	if (strchr(m, 'e')) of |= O_CLOEXEC;
	return of;
}
static FILE *newfile(int fd, int fl) {
	FILE *f = calloc(1, sizeof *f);
	if (!f) return NULL;
	__flushall = flushall;
	f->fd = fd;
	f->flags = fl | OWN;
	f->mode = -1;
	LOCK(L_FILES);
	f->next = files;
	files = f;
	UNLOCK(L_FILES);
	return f;
}
FILE *__stream(const Io *io, void *x, int can) {
	FILE *f = newfile(-1, can);
	if (!f) return NULL;
	f->io = io;
	f->x = x;
	f->mode = _IOFBF;
	return f;
}
FILE *fopen(const char *restrict name, const char *restrict m) {
	int fl, of = modeof(m, &fl);
	if (of < 0) return NULL;
	int fd = open(name, of, 0666);
	if (fd < 0) return NULL;
	FILE *f = newfile(fd, fl);
	if (!f) __close(fd);
	return f;
}
FILE *fdopen(int fd, const char *m) {
	int fl;
	if (modeof(m, &fl) < 0 || fcntl(fd, F_GETFD) < 0) return NULL;
	return newfile(fd, fl);
}
int fclose(FILE *f) {
	TAKE(&f->lock);
	int r = sync1(f), own = f->flags & OWN;
	if (shut(f)) r = EOF;
	if (f->flags & MINE) free(f->buf);
	f->fd = -1;
	f->flags = f->writing = 0;
	f->buf = f->p = f->end = NULL;
	GIVE(&f->lock);
	if (own) {
		LOCK(L_FILES);
		FILE **p = &files;
		while (*p != f) p = &(*p)->next;
		*p = f->next;
		UNLOCK(L_FILES);
		free(f);
	}
	return r;
}
FILE *freopen(const char *restrict name, const char *restrict m, FILE *restrict f) {
	int fl, of = modeof(m, &fl);
	TAKE(&f->lock);
	sync1(f);
	if (of < 0) goto bad;
	if (!name) { errno = EBADF; goto bad; }
	int fd = open(name, of, 0666);
	if (fd < 0) goto bad;
	if (f->io) { shut(f); f->fd = fd; }
	else if (fd != f->fd) { dup2(fd, f->fd); __close(fd); }
	f->flags = fl | (f->flags & (OWN | MINE));
	f->p = f->end = NULL;
	f->writing = 0;
	if (f != stderr) f->mode = -1;
	GIVE(&f->lock);
	return f;
bad:
	GIVE(&f->lock);
	fclose(f);
	return NULL;
}
int fileno(FILE *f) {
	if (f->fd < 0) errno = EBADF;
	return f->fd;
}
int setvbuf(FILE *restrict f, char *restrict b, int mode, size_t n) {
	if (mode < 0 || mode > 2) return -1;
	TAKE(&f->lock);
	sync1(f);
	// our own buffer does as well as the one given
	(void)b; (void)n;
	f->mode = mode;
	GIVE(&f->lock);
	return 0;
}
void setbuf(FILE *restrict f, char *restrict b) { setvbuf(f, b, b ? _IOFBF : _IONBF, BUFSIZ); }

static int seek1(FILE *f, off_t off, int wh) {
	if (sync1(f)) return -1;
	if (seek(f, off, wh) < 0) return -1;
	f->writing = 0;
	f->p = f->end = NULL;
	f->flags &= ~EOFF;
	return 0;
}
int fseeko(FILE *f, off_t off, int wh) { WITH(f, int, seek1(f, off, wh)); }
static off_t tell1(FILE *f) {
	// one of characters isn't as long as its text
	if (f->io) flush1(f);
	off_t at = seek(f, 0, f->writing && f->flags & APP ? SEEK_END : SEEK_CUR);
	if (at < 0) return -1;
	return f->writing ? at + (f->p - f->buf - BACK) : at - (f->end - f->p);
}
off_t ftello(FILE *f) { WITH(f, off_t, tell1(f)); }
int fseek(FILE *f, long off, int wh) { return fseeko(f, off, wh); }
long ftell(FILE *f) {
	off_t at = ftello(f);
	if (at != (long)at) { errno = EOVERFLOW; return -1; }
	return at;
}
void rewind(FILE *f) {
	TAKE(&f->lock);
	seek1(f, 0, SEEK_SET);
	f->flags &= ~ERR;
	GIVE(&f->lock);
}
int fgetpos(FILE *restrict f, fpos_t *restrict p) { return (*p = ftello(f)) < 0 ? -1 : 0; }
int fsetpos(FILE *f, const fpos_t *p) { return fseeko(f, *p, SEEK_SET); }
void clearerr(FILE *f) {
	TAKE(&f->lock);
	f->flags &= ~(ERR | EOFF);
	GIVE(&f->lock);
}
int feof(FILE *f) { return (f->flags & EOFF) != 0; }
int ferror(FILE *f) { return (f->flags & ERR) != 0; }
void perror(const char *s) {
	const char *m = strerror(errno);
	if (s && *s) fprintf(stderr, "%s: %s\n", s, m);
	else fprintf(stderr, "%s\n", m);
}

static void putfile(void *f, const char *s, size_t n) { write1(s, 1, n, f); }
int vfprintf(FILE *restrict f, const char *restrict fmt, va_list ap) {
	TAKE(&f->lock);
	int was = f->flags & ERR, n;
	f->flags &= ~ERR;
	if (f->mode == _IONBF) {
		// whole, not in bits, so others' lines don't get mixed in
		char b[BACK + 512];
		FILE t = *f;
		t.buf = b;
		t.size = 512;
		t.mode = _IOFBF;
		t.writing = 0;
		t.p = t.end = NULL;
		n = __format(putfile, &t, fmt, ap);
		flush1(&t);
		f->flags |= t.flags & ERR;
	} else n = __format(putfile, f, fmt, ap);
	if (f->flags & ERR) n = -1;
	f->flags |= was;
	GIVE(&f->lock);
	return n;
}
typedef struct { char *p; size_t left; } Str;
static void putstr(void *p, const char *s, size_t n) {
	Str *d = p;
	if (n > d->left) n = d->left;
	memcpy(d->p, s, n);
	d->p += n;
	d->left -= n;
}
int vsnprintf(char *restrict b, size_t n, const char *restrict f, va_list ap) {
	Str d = { b, n ? n - 1 : 0 };
	int r = __format(putstr, &d, f, ap);
	if (n) *d.p = 0;
	return r;
}
int vsprintf(char *restrict b, const char *restrict f, va_list ap) { return vsnprintf(b, 0x7fffffff, f, ap); }
int vprintf(const char *restrict f, va_list ap) { return vfprintf(stdout, f, ap); }
int vasprintf(char **restrict s, const char *restrict f, va_list ap) {
	int n = vsnprintf(NULL, 0, f, ap);
	if (n < 0 || !(*s = malloc(n + 1))) return -1;
	return vsnprintf(*s, n + 1, f, ap);
}
static int vdprintf1(int fd, const char *restrict f, va_list ap) {
	char *s;
	int n = vasprintf(&s, f, ap);
	if (n < 0) return -1;
	for (int i = 0; i < n;) {
		ssize_t k = write(fd, s + i, n - i);
		if (k < 0) { n = -1; break; }
		i += k;
	}
	free(s);
	return n;
}
int vdprintf(int fd, const char *restrict f, va_list ap) { WHOLE(int, vdprintf1(fd, f, ap)); }
#define VA(call) va_list ap; va_start(ap, f); int r = call; va_end(ap); return r
int fprintf(FILE *restrict s, const char *restrict f, ...) { VA(vfprintf(s, f, ap)); }
int printf(const char *restrict f, ...) { VA(vfprintf(stdout, f, ap)); }
int dprintf(int fd, const char *restrict f, ...) { VA(vdprintf(fd, f, ap)); }
int snprintf(char *restrict b, size_t n, const char *restrict f, ...) { VA(vsnprintf(b, n, f, ap)); }
int sprintf(char *restrict b, const char *restrict f, ...) { VA(vsprintf(b, f, ap)); }
int asprintf(char **restrict b, const char *restrict f, ...) { VA(vasprintf(b, f, ap)); }

static int getfile(void *f) { return getc_unlocked(f); }
static void ungetfile(void *f, int c) { unget(c, f); }
int vfscanf(FILE *restrict s, const char *restrict f, va_list ap) {
	In i = { getfile, ungetfile, s };
	WITH(s, int, __scan(&i, f, ap));
}
static int getstr(void *p) { const unsigned char **s = p; return **s ? *(*s)++ : -1; }
static void ungetstr(void *p, int c) { if (c >= 0) --*(const char **)p; }
int vsscanf(const char *restrict s, const char *restrict f, va_list ap) {
	In i = { getstr, ungetstr, &s };
	return __scan(&i, f, ap);
}
int vscanf(const char *restrict f, va_list ap) { return vfscanf(stdin, f, ap); }
int fscanf(FILE *restrict s, const char *restrict f, ...) { VA(vfscanf(s, f, ap)); }
int scanf(const char *restrict f, ...) { VA(vfscanf(stdin, f, ap)); }
int sscanf(const char *restrict s, const char *restrict f, ...) { VA(vsscanf(s, f, ap)); }

FILE *tmpfile(void) {
	char n[] = "/tmp/tmpXXXXXX";
	int fd = mkstemp(n);
	if (fd < 0) return NULL;
	unlink(n);
	FILE *f = newfile(fd, R | W);
	if (!f) __close(fd);
	return f;
}
char *tmpnam(char *s) {
	static char b[L_tmpnam];
	if (!s) s = b;
	for (int i = 0; i < 100; i++) {
		unsigned r;
		getentropy(&r, sizeof r);
		snprintf(s, L_tmpnam, "/tmp/t%08x", r);
		if (access(s, F_OK)) return s;
	}
	return NULL;
}

extern char **environ;
FILE *popen(const char *cmd, const char *m) {
	char *sh[] = { "sh", "-c", (char *)cmd, NULL };
	int p[2], rd = *m == 'r';
	if (!rd && *m != 'w') { errno = EINVAL; return NULL; }
	if (pipe2(p, O_CLOEXEC)) return NULL;
	posix_spawn_file_actions_t a;
	posix_spawn_file_actions_init(&a);
	posix_spawn_file_actions_adddup2(&a, p[rd], rd);
	LOCK(L_FILES);
	for (FILE *f = files; f; f = f->next)
		if (f->pid) posix_spawn_file_actions_addclose(&a, f->fd);
	UNLOCK(L_FILES);
	pid_t pid;
	int e = posix_spawnp(&pid, "sh", &a, NULL, sh, environ);
	posix_spawn_file_actions_destroy(&a);
	__close(p[rd]);
	FILE *f = e ? NULL : newfile(p[!rd], rd ? R : W);
	if (e) errno = e;
	if (!f) __close(p[!rd]); else f->pid = pid;
	return f;
}
static int pclose1(FILE *f) {
	int st;
	pid_t pid = f->pid;
	fclose(f);
	while (waitpid(pid, &st, 0) < 0) if (errno != EINTR) return -1;
	return st;
}
int pclose(FILE *f) { WHOLE(int, pclose1(f)); }
// While it runs, keys that signal are for the command, & the end of it isn't told to SIGCHLD's handler
static int system1(const char *cmd) {
	if (!cmd) return 1;
	char *sh[] = { "sh", "-c", (char *)cmd, NULL };
	int st = -1, err = 0;
	pid_t pid;
	struct sigaction no = { .sa_handler = SIG_IGN }, in, quit;
	sigset_t chld = 1ull << SIGCHLD, mask;
	sigprocmask(SIG_BLOCK, &chld, &mask);
	posix_spawnattr_t a = { .flags = POSIX_SPAWN_SETSIGMASK, .mask = mask };
	int e = posix_spawnp(&pid, "sh", NULL, &a, sh, environ);
	if (e) { sigprocmask(SIG_SETMASK, &mask, NULL); return 127 << 8; }
	sigaction(SIGINT, &no, &in);
	sigaction(SIGQUIT, &no, &quit);
	while (waitpid(pid, &st, 0) < 0) if (errno != EINTR) { err = errno; break; }
	sigaction(SIGINT, &in, NULL);
	sigaction(SIGQUIT, &quit, NULL);
	sigprocmask(SIG_SETMASK, &mask, NULL);
	if (err) errno = err;
	return err ? -1 : st;
}
int system(const char *cmd) {
	if (__cancel) __cancel(1);
	WHOLE(int, system1(cmd));
}
