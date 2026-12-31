// What a program can ask about the system. getconf has the same values, in etc/waxos/conf of each layer
#include "wax.h"
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

WAX(cores)(void);

long sysconf(int n) {
	switch (n) {
	case _SC_AIO_LISTIO_MAX: return AIO_LISTIO_MAX;
	case _SC_AIO_MAX: return AIO_MAX;
	case _SC_AIO_PRIO_DELTA_MAX: return AIO_PRIO_DELTA_MAX;
	case _SC_ARG_MAX: return ARG_MAX;
	case _SC_ATEXIT_MAX: return ATEXIT_MAX;
	case _SC_BC_BASE_MAX: return BC_BASE_MAX;
	case _SC_BC_DIM_MAX: return BC_DIM_MAX;
	case _SC_BC_SCALE_MAX: return BC_SCALE_MAX;
	case _SC_BC_STRING_MAX: return BC_STRING_MAX;
	case _SC_CHILD_MAX: return CHILD_MAX;
	case _SC_CLK_TCK: return 100;
	case _SC_COLL_WEIGHTS_MAX: return COLL_WEIGHTS_MAX;
	case _SC_EXPR_NEST_MAX: return EXPR_NEST_MAX;
	case _SC_GETGR_R_SIZE_MAX: case _SC_GETPW_R_SIZE_MAX: return 1024;
	case _SC_HOST_NAME_MAX: return HOST_NAME_MAX;
	case _SC_IOV_MAX: return IOV_MAX;
	case _SC_LINE_MAX: return LINE_MAX;
	case _SC_LOGIN_NAME_MAX: return LOGIN_NAME_MAX;
	case _SC_NGROUPS_MAX: return NGROUPS_MAX;
	case _SC_NPROCESSORS_CONF: case _SC_NPROCESSORS_ONLN: return __wax_cores();
	case _SC_NSIG: return NSIG_MAX;
	case _SC_OPEN_MAX: return OPEN_MAX;
	case _SC_PAGESIZE: return PAGESIZE;
	case _SC_RE_DUP_MAX: return RE_DUP_MAX;
	case _SC_RTSIG_MAX: return RTSIG_MAX;
	case _SC_SEM_VALUE_MAX: return SEM_VALUE_MAX;
	case _SC_SIGQUEUE_MAX: return SIGQUEUE_MAX;
	case _SC_STREAM_MAX: return STREAM_MAX;
	case _SC_SYMLOOP_MAX: return SYMLOOP_MAX;
	case _SC_THREAD_DESTRUCTOR_ITERATIONS: return PTHREAD_DESTRUCTOR_ITERATIONS;
	case _SC_THREAD_KEYS_MAX: return PTHREAD_KEYS_MAX;
	case _SC_THREAD_STACK_MIN: return PTHREAD_STACK_MIN;
	case _SC_TIMER_MAX: return TIMER_MAX;
	case _SC_DELAYTIMER_MAX: return DELAYTIMER_MAX;
	case _SC_TTY_NAME_MAX: return TTY_NAME_MAX;
	case _SC_TZNAME_MAX: return TZNAME_MAX;
	case _SC_ASYNCHRONOUS_IO: return _POSIX_ASYNCHRONOUS_IO;
	case _SC_BARRIERS: return _POSIX_BARRIERS;
	case _SC_CLOCK_SELECTION: return _POSIX_CLOCK_SELECTION;
	case _SC_CPUTIME: return _POSIX_CPUTIME;
	case _SC_FSYNC: return _POSIX_FSYNC;
	case _SC_JOB_CONTROL: return _POSIX_JOB_CONTROL;
	case _SC_MAPPED_FILES: return _POSIX_MAPPED_FILES;
	case _SC_MEMORY_PROTECTION: return _POSIX_MEMORY_PROTECTION;
	case _SC_MONOTONIC_CLOCK: return _POSIX_MONOTONIC_CLOCK;
	case _SC_READER_WRITER_LOCKS: return _POSIX_READER_WRITER_LOCKS;
	case _SC_REALTIME_SIGNALS: return _POSIX_REALTIME_SIGNALS;
	case _SC_REGEXP: return _POSIX_REGEXP;
	case _SC_SAVED_IDS: return _POSIX_SAVED_IDS;
	case _SC_SEMAPHORES: return _POSIX_SEMAPHORES;
	case _SC_SHARED_MEMORY_OBJECTS: return _POSIX_SHARED_MEMORY_OBJECTS;
	case _SC_SHELL: return _POSIX_SHELL;
	case _SC_SPAWN: return _POSIX_SPAWN;
	case _SC_SPIN_LOCKS: return _POSIX_SPIN_LOCKS;
	case _SC_THREADS: return _POSIX_THREADS;
	case _SC_THREAD_ATTR_STACKADDR: return _POSIX_THREAD_ATTR_STACKADDR;
	case _SC_THREAD_ATTR_STACKSIZE: return _POSIX_THREAD_ATTR_STACKSIZE;
#ifdef _POSIX_THREAD_PROCESS_SHARED
	case _SC_THREAD_PROCESS_SHARED: return _POSIX_THREAD_PROCESS_SHARED;
#endif
	case _SC_THREAD_SAFE_FUNCTIONS: return _POSIX_THREAD_SAFE_FUNCTIONS;
	case _SC_TIMEOUTS: return _POSIX_TIMEOUTS;
	case _SC_TIMERS: return _POSIX_TIMERS;
	case _SC_VERSION: return _POSIX_VERSION;
	case _SC_V8_ILP32_OFFBIG: case _SC_V7_ILP32_OFFBIG: return 1;
	case _SC_2_C_BIND: return _POSIX2_C_BIND;
	case _SC_2_C_DEV: return _POSIX2_C_DEV;
	case _SC_2_SW_DEV: return _POSIX2_SW_DEV;
#ifdef _POSIX2_UPE
	case _SC_2_CHAR_TERM: return _POSIX2_CHAR_TERM;
	case _SC_2_UPE: return _POSIX2_UPE;
#endif
	case _SC_2_VERSION: return _POSIX2_VERSION;
	}
	// the others that have a name are options we lack or have no limit
	if (n <= 0 || n > _SC_XOPEN_VERSION) errno = EINVAL;
	return -1;
}

// The same for every file
static long path1(int n) {
	switch (n) {
	case _PC_2_SYMLINKS: case _PC_ASYNC_IO: case _PC_CHOWN_RESTRICTED: case _PC_NO_TRUNC: case _PC_TIMESTAMP_RESOLUTION: return 1;
	case _PC_ALLOC_SIZE_MIN: case _PC_REC_INCR_XFER_SIZE: case _PC_REC_MAX_XFER_SIZE: case _PC_REC_MIN_XFER_SIZE: case _PC_REC_XFER_ALIGN: return 4096;
	case _PC_FILESIZEBITS: return FILESIZEBITS;
	case _PC_LINK_MAX: return LINK_MAX;
	case _PC_MAX_CANON: return MAX_CANON;
	case _PC_MAX_INPUT: return MAX_INPUT;
	case _PC_NAME_MAX: return NAME_MAX;
	case _PC_PATH_MAX: return PATH_MAX;
	case _PC_PIPE_BUF: return PIPE_BUF;
	case _PC_SYMLINK_MAX: return SYMLINK_MAX;
	case _PC_TEXTDOMAIN_MAX: return TEXTDOMAIN_MAX;
	case _PC_VDISABLE: return _POSIX_VDISABLE;
	}
	if (n <= 0 || n > _PC_VDISABLE) errno = EINVAL;
	return -1;
}
long pathconf(const char *p, int n) { struct stat s; return stat(p, &s) ? -1 : path1(n); }
long fpathconf(int fd, int n) { struct stat s; return fstat(fd, &s) ? -1 : path1(n); }

// Gives the size s needs. A name with no value of its own is ""
size_t confstr(int n, char *b, size_t size) {
	if (n <= 0 || n > _CS_V8_ENV) { errno = EINVAL; return 0; }
	return strlcpy(b, n == _CS_PATH ? "/bin" : n == _CS_POSIX_V8_WIDTH_RESTRICTED_ENVS ? "POSIX_V8_ILP32_OFFBIG" : "", size) + 1;
}

// Copies s to b if it fits
static int give(const char *s, char *b, size_t n) { return strlcpy(b, s, n) >= n ? ERANGE : 0; }
int gethostname(char *b, size_t n) { return __ret(give("waxos", b, n) ? ENAMETOOLONG : 0); }
char *getlogin(void) { return "root"; }
int getlogin_r(char *b, size_t n) { return give("root", b, n); }
// The session's own is /dev/tty if it's the console, as that has no other name for all it can be
#define TTY "/dev/tty"
int ttyname_r(int fd, char *b, size_t n) {
	int i[3], g[3];
	char p[16] = TTY;
	if (!isatty(fd)) return errno;
	if (__wax_ttyinfo(__fd(fd), i)) return ENOTTY;
	if (i[0]) snprintf(p, sizeof p, "/dev/pts/%d", i[0] - 1);
	else if (!__wax_pgrp(0, g) && g[1] != i[1]) strcpy(p, "/dev/console");
	return give(p, b, n);
}
char *ttyname(int fd) {
	static char b[16];
	int e = ttyname_r(fd, b, sizeof b);
	return e ? errno = e, NULL : b;
}
char *ctermid(char *b) { return b ? strcpy(b, TTY) : TTY; }
