// candle.sh has compat/posix.h, which all of git includes first, start with this: what its Makefile would set, & what isn't in libc
#ifndef WAXOS_H
#define WAXOS_H
#include <endian.h>
#include <limits.h>
#include <pthread.h>
#include <time.h>
#include <sys/time.h>
#define HAVE_CLOCK_GETTIME 1
#define HAVE_CLOCK_MONOTONIC 1
#define HAVE_DEV_TTY 1
#define HAVE_GETDELIM 1
#define HAVE_GETENTROPY 1
#define HAVE_STRINGS_H 1
#define FREAD_READS_DIRECTORIES 1
#define NO_EXPAT 1
#define NO_GETPAGESIZE 1
#define NO_GETTEXT 1
#define NO_INITGROUPS 1
// mmap's pages are 64 KiB, & what's mapped is a copy anyway
#define NO_MMAP 1
#define NO_OPENSSL 1
#define NO_REGEX 1
#define NO_STRCASESTR 1
#define SHA1_DC 1
#define SHA256_BLK 1

#define NSIG NSIG_MAX
// these are next to the bin it is in, as wick can unbox it to any dir
#define RUNTIME_PREFIX 1
#define BINDIR "bin"
#define DEFAULT_GIT_TEMPLATE_DIR "etc/git/templates"
#define DEFAULT_PAGER "more"
#define ETC_GITATTRIBUTES "etc/gitattributes"
#define ETC_GITCONFIG "etc/gitconfig"
#define FALLBACK_RUNTIME_PREFIX ""
#define GIT_EXEC_PATH "bin"
#define GIT_HOST_CPU "wasm32"
#define GIT_HTML_PATH "share/doc/git-doc"
#define GIT_INFO_PATH "share/info"
#define GIT_LOCALE_PATH "share/locale"
#define GIT_MAN_PATH "share/man"
#define PAGER_ENV "LESS=FRX LV=-c"
#define SHELL_PATH "/bin/sh"

// Where the program is, from argv[0]
const char *git_found(const char *);
// git has buffers of 64 KiB on the stack, which is all that a thread gets here if it does not ask
#define pthread_create(t, attr, f, x) git_thread(t, f, x)
int git_thread(pthread_t *, void *(*)(void *), void *);
char *system_path(const char *);
// Issue 8 took setitimer out. git shows its progress by it, with one timer
#define ITIMER_REAL 0
struct itimerval { struct timeval it_interval, it_value; };
int setitimer(int, const struct itimerval *, struct itimerval *);
#endif
