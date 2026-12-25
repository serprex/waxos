// libc has no getrlimit yet. How many files can be open is asked for in another way, & can't be changed
#include <errno.h>
#include <unistd.h>
#include <sys/time.h>
#define RUSAGE_SELF 0
#define RUSAGE_CHILDREN (-1)
// The last two aren't counted, so they are 0
struct rusage { struct timeval ru_utime, ru_stime; long ru_nvcsw, ru_nivcsw; };
int getrusage(int, struct rusage *);
static inline int getrusage0(int who, struct rusage *r) {
	r->ru_nvcsw = r->ru_nivcsw = 0;
	return getrusage(who, r);
}
#define getrusage getrusage0
typedef unsigned long long rlim_t;
struct rlimit { rlim_t rlim_cur, rlim_max; };
#define RLIMIT_NOFILE 7
static inline int getrlimit(int what, struct rlimit *l) {
	l->rlim_cur = l->rlim_max = sysconf(_SC_OPEN_MAX);
	return 0;
}
static inline int setrlimit(int what, const struct rlimit *l) { return errno = EPERM, -1; }
