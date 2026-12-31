// What waxos gives programs, see os_names in layers/os/os.wa, & what libc's files share
#ifndef _WAX_H
#define _WAX_H
#include <stdint.h>
#include <stddef.h>
#include <stdarg.h>
#include <errno.h>

// static, as each file that uses one imports it
#define WASI(name) static _Import("wasi_snapshot_preview1", #name) int __wasi_##name
#define WAX(name) static _Import("waxos", #name) int __wax_##name

typedef struct { const void *p; unsigned n; } Iovec;
// What poll_oneoff waits for & what it gives, see op_poll in layers/os/os.wa. Types: 0 a clock, 1 to read, 2 to write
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
WASI(sched_yield)(void);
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
WASI(path_unlink_file)(int, const char *, int);
WASI(path_remove_directory)(int, const char *, int);
WASI(path_rename)(int, const char *, int, int, const char *, int);
WASI(path_link)(int, int, const char *, int, int, const char *, int);
WASI(path_symlink)(const char *, int, int, const char *, int);
WASI(path_readlink)(int, const char *, int, char *, int, int *);
WASI(path_filestat_get)(int, int, const char *, int, void *);
WASI(path_filestat_set_times)(int, int, const char *, int, long long, long long, int);
WAX(open)(int, const char *, int, int, int, int, int, int *);
WAX(mkdir)(int, const char *, int, int);
WAX(kill)(int, int);
WAX(signal)(int, int);
WAX(sigtake)(void);
WAX(sigfrom)(int, int *);
WAX(hold)(unsigned long long, int, unsigned long long *);
WAX(sigpending)(unsigned long long *);
WAX(sigwait)(unsigned long long, long long, void *);
WAX(sigqueue)(int, int, int, int);
WAX(thread_kill)(int, int);
WAX(thread_wait32)(_Atomic int *, int, long long);
// Wakes up to n threads that wait for the int at a, or all with -1. Gives how many
#define WAKE(a, n) __asm__(int, "memory.atomic.notify", a, n)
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
WAX(ttyinfo)(int, int *);
WAX(pty)(int, int *);
WAX(getppid)(void);
WAX(arg0)(const char *, int);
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
WAX(limit)(int, int, void *);
WAX(nice)(int, int, int, int, int *);
WAX(fds)(void);

// Locks, for what threads share. These two are only there once a second thread is made, so a program with one just looks at
// a pointer. See thread.c
typedef struct { _Atomic int state; const int *by; int deep; } Lock;
extern int (*__take)(Lock *, int wait);
extern void (*__give)(Lock *);
// While a thread has any it isn't cancelled, see __cancel
#define TAKE(l) do if (__take) __take(l, 1); while (0)
#define GIVE(l) do if (__take) __give(l); while (0)
// libc's own, in the order they're taken in. fork takes all of these. None is held while a program's function runs, but for a signal's.
// A lock can be static in its file instead if no other is taken under it, & a forked child may hang on it
// A FILE starts with one too. L_FILES is for their list, & who has that never waits for a FILE's
enum { L_EXITS, L_TEXTS, L_IDS, L_FILES, L_FDS, L_SIGNALS, L_MAPS, L_HEAP, LOCKS };
extern Lock __locks[];
extern _Atomic int __threads;       // how many there are. With the last one the program ends
#define LOCK(n) TAKE(&__locks[n])
#define UNLOCK(n) GIVE(&__locks[n])

extern void (*__flushall)(void);   // stdio's, once it's used
extern void (*__atexits)(void);
extern void (*__atfork)(int when);  // pthread_atfork's: 0 before, 1 after in the parent, 2 in the child
// posix-xsi's, once shmat was called. As __atfork, but also 3 before exec, & 4 once that failed
extern void (*__attached)(int when);
// & this once a robust mutex that processes share was locked: a thread is about to end
extern void (*__ending)(void);
// Runs the handlers of signals that came, once there are any. e is what a call that can wait gave. Gives whether to make
// it again. again: SA_RESTART counts for this call
extern int (*__came)(int e, int again);
#define WAIT(e, again, call) do e = call; while (__came && __came(e, again))
void __watch(void);                // has that be there
// Whether this thread was cancelled & can end now. With act it ends then. Only there once pthread_cancel was called
extern int (*__cancel)(int act);
extern _Thread_local int __nocancel; // how many reasons there are not to: locks it has, or a function that has to finish
#define WHOLE(type, call) do { __nocancel++; type r = call; __nocancel--; return r; } while (0)
// WAIT for a function that can be cancelled. e is ECANCELED then, & __ret ends the thread. So before that, what it has is given back
#define POINT(e, again, call) do { if (__cancel && __cancel(0)) { e = ECANCELED; break; } e = call; } while (__came && __came(e, again))
// ppoll's & pselect's mask. Gives whether a handler ran, so there's no wait
int __sigmasked(const unsigned long long *m, unsigned long long *old);
int __ret(int e);                  // 0, or -1 with errno set. See POINT too
int __point(_Atomic int *a, int v, long long until);  // thread_wait32, see sem.c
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
int __rw(int fd, const Iovec *v, int n, int *got, int out, int can); // read & write. Gives an errno. can: it can be cancelled
int __close(int fd);               // close for libc itself, which isn't cancelled
int __open(const char *p, int flags); // & open, for a file that's there
int *__dirat(int host);            // where posix_getdents is in a dir, by the host's number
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
int __mbmax(void);
extern int __mbglobal;             // setlocale's
extern _Thread_local int __mbmine; // uselocale's, or 0
#define WIDE(c) ((c) < 128 ? (c) : 0xdf00 | (c))
int __putwc(char *s, unsigned c);  // c as the locale has it, or -1
size_t __getutf8(wchar_t *w, const char *s, size_t n, void *st); // mbrtowc, always from UTF-8
#endif
