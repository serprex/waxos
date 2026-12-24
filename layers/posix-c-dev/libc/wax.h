// What waxos gives programs, see os_names in os/os.wa, & what libc's files share
#include <stdint.h>
#include <stddef.h>
#include <stdarg.h>
#include <errno.h>

// static, as each file that uses one imports it
#define WASI(name) static _Import("wasi_snapshot_preview1", #name) int __wasi_##name
#define WAX(name) static _Import("waxos", #name) int __wax_##name

typedef struct { const void *p; unsigned n; } Iovec;
// What poll_oneoff waits for & what it gives, see op_poll in os/os.wa. Types: 0 a clock, 1 to read, 2 to write
typedef struct { long long data; int type, pad, id, pad2; long long time, prec; int abs, pad3; } Sub;
// gone: 1 the other end is gone, 2 a socket has an error
typedef struct { long long data; short err; char type; long long n; short gone; } Event;

WASI(args_sizes_get)(int *, int *);
WASI(args_get)(char **, char *);
WASI(environ_sizes_get)(int *, int *);
WASI(environ_get)(char **, char *);
static _Import("wasi_snapshot_preview1", "proc_exit") void __wasi_proc_exit(int);
WASI(clock_time_get)(int, long long, unsigned long long *);
WASI(clock_res_get)(int, unsigned long long *);
WASI(poll_oneoff)(const void *, void *, int, int *);
WASI(random_get)(void *, int);
WASI(fd_write)(int, const Iovec *, int, int *);
WASI(fd_read)(int, const Iovec *, int, int *);
WASI(fd_pwrite)(int, const Iovec *, int, long long, int *);
WASI(fd_pread)(int, const Iovec *, int, long long, int *);
WASI(fd_seek)(int, long long, int, long long *);
WASI(fd_close)(int);
WASI(fd_fdstat_get)(int, void *);
WASI(fd_fdstat_set_flags)(int, int);
WASI(fd_prestat_get)(int, void *);
WASI(fd_readdir)(int, void *, int, long long, int *);
WASI(fd_filestat_get)(int, void *);
WASI(fd_filestat_set_size)(int, long long);
WASI(fd_filestat_set_times)(int, long long, long long, int);
WASI(fd_sync)(int);
WASI(path_open)(int, int, const char *, int, int, long long, long long, int, int *);
WASI(path_create_directory)(int, const char *, int);
WASI(path_unlink_file)(int, const char *, int);
WASI(path_remove_directory)(int, const char *, int);
WASI(path_rename)(int, const char *, int, int, const char *, int);
WASI(path_link)(int, int, const char *, int, int, const char *, int);
WASI(path_symlink)(const char *, int, int, const char *, int);
WASI(path_readlink)(int, const char *, int, char *, int, int *);
WASI(path_filestat_get)(int, int, const char *, int, void *);
WASI(path_filestat_set_times)(int, int, const char *, int, long long, long long, int);
WAX(kill)(int, int);
WAX(signal)(int, int);
WAX(sigtake)(void);
WAX(sigfrom)(int, int *);
WAX(hold)(int, int);
WAX(timer)(int, int, long long, long long, long long *);
WAX(group)(int);
WAX(pgrp)(int, int *);
WAX(setpgid)(int, int);
WAX(setsid)(void);
static _Import("waxos", "front") void __wax_front(int);
WAX(ttyget)(int, void *);
WAX(ttyset)(int, const void *);
WAX(ttysize)(int, int, int);
WAX(ttymay)(int);
WAX(getppid)(void);
WAX(spawn)(const char *, int, const char *, int, const int *, int, int *);
WAX(exec)(const char *, int, const char *, int, const int *, int);
WAX(wait)(int, int, int *);
WAX(times)(unsigned long long *);
WAX(pipe)(int *);
WAX(chdir)(const char *, int);
WAX(getcwd)(char *, int, int *);
WAX(fdpath)(int, char *, int, int *);
WAX(getpid)(void);
WAX(fork)(int *);
WAX(stat)(const char *, int, int, void *);
WAX(fstat)(int, void *);
WAX(chmod)(const char *, int, int);
WAX(chown)(const char *, int, int, int, int);
WAX(fdchmod)(int, int);
WAX(fdchown)(int, int, int);
WAX(lock)(int, int, void *);
WAX(umask)(int);
WAX(statvfs)(const char *, int, unsigned long long *);
WAX(mkfifo)(const char *, int, int);
WAX(sock)(int, int, int, int *);
WAX(sockpair)(int, int, int, int *);
WAX(bind)(int, const void *, int);
WAX(connect)(int, const void *, int);
WAX(listen)(int, int);
WAX(accept)(int, int, int *, void *);
WAX(send)(int, const Iovec *, int, int, const void *, int, int *);
WAX(recv)(int, const Iovec *, int, int, void *, int *);
WAX(shutdown)(int, int);
WAX(sockname)(int, int, int *, void *);
WAX(sockget)(int, int, int *);
WAX(sockset)(int, int, int, int);
WAX(nameservers)(char *, int, int *);

extern void (*__flushall)(void);   // stdio's, once it's used
extern void (*__atexits)(void);
// Runs the handlers of signals that came, once there are any. e is what a call that can wait gave. Gives whether to make
// it again. again: SA_RESTART counts for this call, or with -1 the host gets back those that are held, for exec
extern int (*__came)(int e, int again);
#define WAIT(e, again, call) do e = call; while (__came && __came(e, again))
// ppoll's & pselect's mask. Gives whether a handler ran, so there's no wait
int __sigmasked(const unsigned long long *m, unsigned long long *old);
int __ret(int e);                  // 0, or -1 with errno set
int __fd(int fd);                  // the host's number for fd, or -1
int __newfd(int host, int from, int flags); // ours for a new host fd
int __cwd(void);                   // the fd paths are from
// p from dir as a path the host's own calls can take, in b, of PATH_MAX, if it has to be made. NULL with errno set
const char *__at(int dir, const char *p, char *b);
enum { TIMERS = 33 };              // timers of timer_create by number. 0 is alarm's
extern unsigned char __timer[];     // for each: its signal & 1, 0 when there's none
void __forked(void);               // in signal.c
extern int __over[];               // how often each went by unseen, as of its last signal
long long __now(int clock);
int __rw(int fd, const Iovec *v, int n, int *got, int out); // read & write. Gives an errno
void __piped(int h);               // SIGPIPE, after a write to h gave EPIPE
extern int __dirat[];              // where posix_getdents is, by the host's number for a dir
int __isdir(int host);
// A stream that isn't on an fd. Each of these gets x. read & write give how many bytes, or -1 with errno set
typedef struct {
	int (*read)(void *x, char *b, int n), (*write)(void *x, const char *b, int n);
	long long (*seek)(void *x, long long off, int wh);
	void (*close)(void *x);
} Io;
struct __file *__stream(const Io *io, void *x, int can); // can: 1 read, 2 write
// A locale_t: for each category a bit, 1 << LC_CTYPE & so on, which is set when it's C.UTF-8's & not C's
struct __locale { int utf8; };
int __isutf8(int c, struct __locale *l); // for category c. l can be NULL for the one in use

#define bitsof(x) __asm__(unsigned long long, "i64.reinterpret_f64", x)

// A double's decimal digits. With nd digits, or with fix that many after the point. Gives how many digits are
// in buf & where the point is
int __digits(double v, int nd, int fix, char *buf, int *point);
enum { DIGITS = 1600 };
// Reads a number from next(p), which gives -1 at the end. At most max characters. Gives how many it took that
// make the number, 0 for none, & those read past it
double __readnum(int (*next)(void *), void *p, int max, int flt, int *took, int *read);
typedef void (*Put)(void *, const char *, size_t);
int __format(Put put, void *p, const char *f, va_list ap);
typedef struct { int (*get)(void *); void (*unget)(void *, int); void *p; } In;
int __scan(In *in, const char *f, va_list ap);
// How long a character can be: 1 in C, where each byte is one, & 4 in C.UTF-8. Bytes past ASCII are WIDE(c) in C,
// which are numbers Unicode keeps free
extern int __mbmax;
#define WIDE(c) ((c) < 128 ? (c) : 0xdf00 | (c))
int __putwc(char *s, unsigned c);  // c as the locale has it, or -1
size_t __getutf8(wchar_t *w, const char *s, size_t n, void *st); // mbrtowc, always from UTF-8
