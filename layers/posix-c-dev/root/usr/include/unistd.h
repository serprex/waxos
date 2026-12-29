#ifndef _UNISTD_H
#define _UNISTD_H
#include <sys/types.h>
#include <stdint.h>
#define _POSIX_VERSION 202405L
#define _POSIX2_VERSION 202405L
#define _POSIX2_C_BIND 202405L
#define _POSIX2_C_DEV 202405L
#define _POSIX2_SW_DEV 202405L
// An option that isn't here isn't there
#define _POSIX_BARRIERS 202405L
#define _POSIX_CHOWN_RESTRICTED 1
#define _POSIX_CLOCK_SELECTION 202405L
#define _POSIX_CPUTIME 202405L
#define _POSIX_FSYNC 202405L
#define _POSIX_JOB_CONTROL 1
#define _POSIX_MAPPED_FILES 202405L
#define _POSIX_MEMORY_PROTECTION 202405L
#define _POSIX_MONOTONIC_CLOCK 202405L
#define _POSIX_NO_TRUNC 1
#define _POSIX_READER_WRITER_LOCKS 202405L
#define _POSIX_REGEXP 1
#define _POSIX_SAVED_IDS 1
#define _POSIX_SEMAPHORES 202405L
#define _POSIX_SHARED_MEMORY_OBJECTS 202405L
#define _POSIX_SHELL 1
#define _POSIX_SPAWN 202405L
#define _POSIX_SPIN_LOCKS 202405L
#define _POSIX_THREADS 202405L
#define _POSIX_THREAD_ATTR_STACKADDR 202405L
#define _POSIX_THREAD_ATTR_STACKSIZE 202405L
#define _POSIX_THREAD_SAFE_FUNCTIONS 202405L
#define _POSIX_TIMEOUTS 202405L
#define _POSIX_TIMERS 202405L
#define _POSIX_TIMESTAMP_RESOLUTION 1
#define _POSIX_VDISABLE 0
#define _POSIX_V7_ILP32_OFFBIG 1
#define _POSIX_V8_ILP32_OFFBIG 1
#define STDIN_FILENO 0
#define STDOUT_FILENO 1
#define STDERR_FILENO 2
#define F_OK 0
#define X_OK 1
#define W_OK 2
#define R_OK 4
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define POSIX_CLOSE_RESTART 1
#define _SC_ARG_MAX 1
#define _SC_CLK_TCK 2
#define _SC_OPEN_MAX 3
#define _SC_PAGESIZE 4
#define _SC_PAGE_SIZE 4
#define _SC_NPROCESSORS_ONLN 5
#define _SC_LINE_MAX 6
#define _SC_GETPW_R_SIZE_MAX 7
#define _SC_GETGR_R_SIZE_MAX 8
#define _SC_AIO_LISTIO_MAX 9
#define _SC_AIO_MAX 10
#define _SC_AIO_PRIO_DELTA_MAX 11
#define _SC_ATEXIT_MAX 12
#define _SC_BC_BASE_MAX 13
#define _SC_BC_DIM_MAX 14
#define _SC_BC_SCALE_MAX 15
#define _SC_BC_STRING_MAX 16
#define _SC_CHILD_MAX 17
#define _SC_COLL_WEIGHTS_MAX 18
#define _SC_DELAYTIMER_MAX 19
#define _SC_EXPR_NEST_MAX 20
#define _SC_HOST_NAME_MAX 21
#define _SC_IOV_MAX 22
#define _SC_LOGIN_NAME_MAX 23
#define _SC_MQ_OPEN_MAX 24
#define _SC_MQ_PRIO_MAX 25
#define _SC_NGROUPS_MAX 26
#define _SC_NPROCESSORS_CONF 27
#define _SC_NSIG 28
#define _SC_RE_DUP_MAX 29
#define _SC_RTSIG_MAX 30
#define _SC_SEM_NSEMS_MAX 31
#define _SC_SEM_VALUE_MAX 32
#define _SC_SIGQUEUE_MAX 33
#define _SC_STREAM_MAX 34
#define _SC_SYMLOOP_MAX 35
#define _SC_THREAD_DESTRUCTOR_ITERATIONS 36
#define _SC_THREAD_KEYS_MAX 37
#define _SC_THREAD_STACK_MIN 38
#define _SC_THREAD_THREADS_MAX 39
#define _SC_TIMER_MAX 40
#define _SC_TTY_NAME_MAX 41
#define _SC_TZNAME_MAX 42
#define _SC_ADVISORY_INFO 43
#define _SC_ASYNCHRONOUS_IO 44
#define _SC_BARRIERS 45
#define _SC_CLOCK_SELECTION 46
#define _SC_CPUTIME 47
#define _SC_DEVICE_CONTROL 48
#define _SC_FSYNC 49
#define _SC_IPV6 50
#define _SC_JOB_CONTROL 51
#define _SC_MAPPED_FILES 52
#define _SC_MEMLOCK 53
#define _SC_MEMLOCK_RANGE 54
#define _SC_MEMORY_PROTECTION 55
#define _SC_MESSAGE_PASSING 56
#define _SC_MONOTONIC_CLOCK 57
#define _SC_PRIORITIZED_IO 58
#define _SC_PRIORITY_SCHEDULING 59
#define _SC_RAW_SOCKETS 60
#define _SC_READER_WRITER_LOCKS 61
#define _SC_REALTIME_SIGNALS 62
#define _SC_REGEXP 63
#define _SC_SAVED_IDS 64
#define _SC_SEMAPHORES 65
#define _SC_SHARED_MEMORY_OBJECTS 66
#define _SC_SHELL 67
#define _SC_SPAWN 68
#define _SC_SPIN_LOCKS 69
#define _SC_SPORADIC_SERVER 70
#define _SC_SS_REPL_MAX 71
#define _SC_SYNCHRONIZED_IO 72
#define _SC_THREAD_ATTR_STACKADDR 73
#define _SC_THREAD_ATTR_STACKSIZE 74
#define _SC_THREAD_CPUTIME 75
#define _SC_THREAD_PRIO_INHERIT 76
#define _SC_THREAD_PRIO_PROTECT 77
#define _SC_THREAD_PRIORITY_SCHEDULING 78
#define _SC_THREAD_PROCESS_SHARED 79
#define _SC_THREAD_ROBUST_PRIO_INHERIT 80
#define _SC_THREAD_ROBUST_PRIO_PROTECT 81
#define _SC_THREAD_SAFE_FUNCTIONS 82
#define _SC_THREAD_SPORADIC_SERVER 83
#define _SC_THREADS 84
#define _SC_TIMEOUTS 85
#define _SC_TIMERS 86
#define _SC_TYPED_MEMORY_OBJECTS 87
#define _SC_VERSION 88
#define _SC_V7_ILP32_OFF32 89
#define _SC_V7_ILP32_OFFBIG 90
#define _SC_V7_LP64_OFF64 91
#define _SC_V7_LPBIG_OFFBIG 92
#define _SC_V8_ILP32_OFF32 93
#define _SC_V8_ILP32_OFFBIG 94
#define _SC_V8_LP64_OFF64 95
#define _SC_V8_LPBIG_OFFBIG 96
#define _SC_2_C_BIND 97
#define _SC_2_C_DEV 98
#define _SC_2_CHAR_TERM 99
#define _SC_2_FORT_RUN 100
#define _SC_2_LOCALEDEF 101
#define _SC_2_SW_DEV 102
#define _SC_2_UPE 103
#define _SC_2_VERSION 104
#define _SC_XOPEN_CRYPT 105
#define _SC_XOPEN_ENH_I18N 106
#define _SC_XOPEN_REALTIME 107
#define _SC_XOPEN_REALTIME_THREADS 108
#define _SC_XOPEN_SHM 109
#define _SC_XOPEN_UNIX 110
#define _SC_XOPEN_UUCP 111
#define _SC_XOPEN_VERSION 112
#define _PC_2_SYMLINKS 1
#define _PC_ALLOC_SIZE_MIN 2
#define _PC_ASYNC_IO 3
#define _PC_CHOWN_RESTRICTED 4
#define _PC_FALLOC 5
#define _PC_FILESIZEBITS 6
#define _PC_LINK_MAX 7
#define _PC_MAX_CANON 8
#define _PC_MAX_INPUT 9
#define _PC_NAME_MAX 10
#define _PC_NO_TRUNC 11
#define _PC_PATH_MAX 12
#define _PC_PIPE_BUF 13
#define _PC_PRIO_IO 14
#define _PC_REC_INCR_XFER_SIZE 15
#define _PC_REC_MAX_XFER_SIZE 16
#define _PC_REC_MIN_XFER_SIZE 17
#define _PC_REC_XFER_ALIGN 18
#define _PC_SYMLINK_MAX 19
#define _PC_SYNC_IO 20
#define _PC_TEXTDOMAIN_MAX 21
#define _PC_TIMESTAMP_RESOLUTION 22
#define _PC_VDISABLE 23
#define _CS_PATH 1
#define _CS_POSIX_V7_WIDTH_RESTRICTED_ENVS 2
#define _CS_POSIX_V7_ILP32_OFF32_CFLAGS 3
#define _CS_POSIX_V7_ILP32_OFF32_LDFLAGS 4
#define _CS_POSIX_V7_ILP32_OFF32_LIBS 5
#define _CS_POSIX_V7_ILP32_OFFBIG_CFLAGS 6
#define _CS_POSIX_V7_ILP32_OFFBIG_LDFLAGS 7
#define _CS_POSIX_V7_ILP32_OFFBIG_LIBS 8
#define _CS_POSIX_V7_LP64_OFF64_CFLAGS 9
#define _CS_POSIX_V7_LP64_OFF64_LDFLAGS 10
#define _CS_POSIX_V7_LP64_OFF64_LIBS 11
#define _CS_POSIX_V7_LPBIG_OFFBIG_CFLAGS 12
#define _CS_POSIX_V7_LPBIG_OFFBIG_LDFLAGS 13
#define _CS_POSIX_V7_LPBIG_OFFBIG_LIBS 14
#define _CS_POSIX_V7_THREADS_CFLAGS 15
#define _CS_POSIX_V7_THREADS_LDFLAGS 16
#define _CS_POSIX_V8_WIDTH_RESTRICTED_ENVS 17
#define _CS_POSIX_V8_ILP32_OFF32_CFLAGS 18
#define _CS_POSIX_V8_ILP32_OFF32_LDFLAGS 19
#define _CS_POSIX_V8_ILP32_OFF32_LIBS 20
#define _CS_POSIX_V8_ILP32_OFFBIG_CFLAGS 21
#define _CS_POSIX_V8_ILP32_OFFBIG_LDFLAGS 22
#define _CS_POSIX_V8_ILP32_OFFBIG_LIBS 23
#define _CS_POSIX_V8_LP64_OFF64_CFLAGS 24
#define _CS_POSIX_V8_LP64_OFF64_LDFLAGS 25
#define _CS_POSIX_V8_LP64_OFF64_LIBS 26
#define _CS_POSIX_V8_LPBIG_OFFBIG_CFLAGS 27
#define _CS_POSIX_V8_LPBIG_OFFBIG_LDFLAGS 28
#define _CS_POSIX_V8_LPBIG_OFFBIG_LIBS 29
#define _CS_POSIX_V8_THREADS_CFLAGS 30
#define _CS_POSIX_V8_THREADS_LDFLAGS 31
#define _CS_V7_ENV 32
#define _CS_V8_ENV 33
extern char **environ, *optarg;
extern int optind, opterr, optopt;
int access(const char *, int), faccessat(int, const char *, int, int), chdir(const char *), fchdir(int), chown(const char *, uid_t, gid_t), lchown(const char *, uid_t, gid_t), close(int), posix_close(int, int);
int fchown(int, uid_t, gid_t), fchownat(int, const char *, uid_t, gid_t, int);
int dup(int), dup2(int, int), dup3(int, int, int), pipe(int *), pipe2(int *, int);
int execl(const char *, const char *, ...), execle(const char *, const char *, ...), execlp(const char *, const char *, ...), execv(const char *, char *const *);
int execve(const char *, char *const *, char *const *), execvp(const char *, char *const *);
_Noreturn void _exit(int);
int ftruncate(int, off_t), truncate(const char *, off_t), fsync(int), fdatasync(int), isatty(int), getopt(int, char *const *, const char *);
int link(const char *, const char *), rmdir(const char *), symlink(const char *, const char *), unlink(const char *);
int linkat(int, const char *, int, const char *, int), symlinkat(const char *, int, const char *), unlinkat(int, const char *, int);
ssize_t readlink(const char *restrict, char *restrict, size_t), readlinkat(int, const char *restrict, char *restrict, size_t);
pid_t fork(void), _Fork(void), getpid(void), getppid(void), getpgid(pid_t), getpgrp(void), getsid(pid_t), setsid(void), tcgetpgrp(int);
uid_t getuid(void), geteuid(void);
gid_t getgid(void), getegid(void);
int setpgid(pid_t, pid_t), setuid(uid_t), seteuid(uid_t), setgid(gid_t), setegid(gid_t), getgroups(int, gid_t *);
char *getcwd(char *, size_t), *getlogin(void), *ttyname(int);
int getlogin_r(char *, size_t), ttyname_r(int, char *, size_t), gethostname(char *, size_t), tcsetpgrp(int, pid_t);
off_t lseek(int, off_t, int);
ssize_t read(int, void *, size_t), write(int, const void *, size_t), pread(int, void *, size_t, off_t), pwrite(int, const void *, size_t, off_t);
int pause(void);
unsigned alarm(unsigned);
unsigned sleep(unsigned);
long sysconf(int), pathconf(const char *, int), fpathconf(int, int);
size_t confstr(int, char *, size_t);
int getentropy(void *, size_t);
#ifdef _XOPEN_SOURCE
#define F_ULOCK 0
#define F_LOCK 1
#define F_TLOCK 2
#define F_TEST 3
int lockf(int, int, off_t);
long gethostid(void);
int nice(int);
int getresuid(uid_t *restrict, uid_t *restrict, uid_t *restrict), getresgid(gid_t *restrict, gid_t *restrict, gid_t *restrict);
void swab(const void *restrict, void *restrict, ssize_t), sync(void);
#endif
#endif
