#ifndef _UNISTD_H
#define _UNISTD_H
#include <sys/types.h>
#include <stdint.h>
#define _POSIX_VERSION 202405L
#define _POSIX2_VERSION 202405L
#define _POSIX2_C_DEV 202405L
#define _POSIX2_SW_DEV 202405L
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
#define _SC_ARG_MAX 1
#define _SC_CLK_TCK 2
#define _SC_OPEN_MAX 3
#define _SC_PAGESIZE 4
#define _SC_PAGE_SIZE 4
#define _SC_NPROCESSORS_ONLN 5
#define _SC_LINE_MAX 6
#define _SC_GETPW_R_SIZE_MAX 7
#define _SC_GETGR_R_SIZE_MAX 8
extern char **environ, *optarg;
extern int optind, opterr, optopt;
int access(const char *, int), chdir(const char *), chown(const char *, uid_t, gid_t), lchown(const char *, uid_t, gid_t), close(int);
int dup(int), dup2(int, int), execl(const char *, const char *, ...), execlp(const char *, const char *, ...), execv(const char *, char *const *);
int execve(const char *, char *const *, char *const *), execvp(const char *, char *const *);
_Noreturn void _exit(int);
int ftruncate(int, off_t), truncate(const char *, off_t), fsync(int), fdatasync(int), isatty(int), link(const char *, const char *);
int pipe(int *), rmdir(const char *), symlink(const char *, const char *), unlink(const char *), getopt(int, char *const *, const char *);
pid_t fork(void), getpid(void), getppid(void), getpgrp(void), getsid(pid_t);
uid_t getuid(void), geteuid(void);
gid_t getgid(void), getegid(void);
char *getcwd(char *, size_t);
off_t lseek(int, off_t, int);
ssize_t read(int, void *, size_t), write(int, const void *, size_t), pread(int, void *, size_t, off_t), pwrite(int, const void *, size_t, off_t);
ssize_t readlink(const char *restrict, char *restrict, size_t);
unsigned sleep(unsigned);
long sysconf(int);
int getentropy(void *, size_t);
#ifdef _XOPEN_SOURCE
long gethostid(void);
int getresuid(uid_t *restrict, uid_t *restrict, uid_t *restrict), getresgid(gid_t *restrict, gid_t *restrict, gid_t *restrict);
void swab(const void *restrict, void *restrict, ssize_t), sync(void);
#endif
#endif
