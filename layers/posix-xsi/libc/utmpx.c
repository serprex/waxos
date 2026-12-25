// <utmpx.h>: who's logged in. The records are in a file in /dev/shm, so they're gone when waxos ends. Nothing in waxos writes any, so until a
// program does there are two: when waxos started, & root on tty. Both have the time the first program started
#include "../../posix-c-dev/libc/wax.h"
#include <fcntl.h>
#include <string.h>
#include <unistd.h>
#include <utmpx.h>

WAX(proc)(int pid, void *, int, int *);

static const char path[] = "/dev/shm/utmpx";
static int fd = -1;
static long at;	// the record that's read next
static struct utmpx last;	// what these functions give

static struct timeval when(long long ns) { return (struct timeval){ ns / 1000000000, ns / 1000 % 1000000 }; }
// The records there are without a file. Gives how many
static int first(struct utmpx *u) {
	struct { int pid, parent, state, args; long long start, cpu, memory; } p;	// proc gives no times for less than this
	int n;
	if (__wax_proc(0, &p, sizeof p, &n)) return 0;
	u[0] = (struct utmpx){ .ut_type = BOOT_TIME, .ut_tv = when(p.start) };
	u[1] = (struct utmpx){ "root", "tty", "tty", p.pid, USER_PROCESS, when(p.start) };
	return 2;
}
// Reads record i. Gives 1, 0 if there's none, or -1
static int load(long i, struct utmpx *u) {
	struct utmpx two[2];
	ssize_t n = 0;
	if (fd < 0 && (fd = open(path, O_RDONLY | O_CLOEXEC)) < 0 && errno != ENOENT) return -1;
	if (fd >= 0 && (n = pread(fd, u, sizeof *u, (off_t)i * sizeof *u))) return n < 0 ? -1 : n == sizeof *u;
	// the file is empty until its first write
	if (i > 1 || (fd >= 0 && lseek(fd, 0, SEEK_END))) return 0;
	if (i >= first(two)) return 0;
	*u = two[i];
	return 1;
}
static int process(int type) { return type >= USER_PROCESS && type <= DEAD_PROCESS; }
static int sameid(const struct utmpx *a, const struct utmpx *b) {
	if (process(a->ut_type)) return process(b->ut_type) && !strncmp(a->ut_id, b->ut_id, sizeof a->ut_id);
	return a->ut_type != EMPTY && a->ut_type == b->ut_type;
}
static int sameline(const struct utmpx *a, const struct utmpx *b) {
	return (b->ut_type == USER_PROCESS || b->ut_type == LOGIN_PROCESS) && !strncmp(a->ut_line, b->ut_line, sizeof a->ut_line);
}
static int any(const struct utmpx *a, const struct utmpx *b) { return 1; }

// The next that's the same as a, which can be last
static struct utmpx *next(const struct utmpx *a, int (*same)(const struct utmpx *, const struct utmpx *)) {
	struct utmpx u;
	while (load(at, &u) > 0) {
		at++;
		if (!same(a, &u)) continue;
		last = u;
		return &last;
	}
	return NULL;
}
struct utmpx *getutxent(void) { WHOLE(struct utmpx *, next(NULL, any)); }
struct utmpx *getutxid(const struct utmpx *a) { WHOLE(struct utmpx *, next(a, sameid)); }
struct utmpx *getutxline(const struct utmpx *a) { WHOLE(struct utmpx *, next(a, sameline)); }

static int write1(int f, const void *p, size_t n, long i) {
	errno = ENOSPC;	// if only a part fits
	return pwrite(f, p, n, (off_t)i * sizeof(struct utmpx)) == (ssize_t)n ? 0 : -1;
}
static struct utmpx *put(const struct utmpx *a) {
	struct flock l = { .l_type = F_WRLCK, .l_whence = SEEK_SET };
	struct utmpx u, two[2];
	ssize_t n;
	int e;
	if (a->ut_type != BOOT_TIME && a->ut_type != OLD_TIME && a->ut_type != NEW_TIME && !process(a->ut_type)) return errno = EINVAL, NULL;
	// one that getutxent has open is only for reading
	int f = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
	if (f < 0) return NULL;
	if (fcntl(f, F_SETLKW, &l)) goto fail;
	if ((n = lseek(f, 0, SEEK_END)) < 0 || (!n && write1(f, two, first(two) * sizeof *two, 0))) goto fail;
	// from the start, so that there's never a second one
	long i = 0;
	while ((n = pread(f, &u, sizeof u, (off_t)i * sizeof u)) == sizeof u && !sameid(a, &u)) i++;
	if (n < 0 || write1(f, a, sizeof *a, i)) goto fail;
	close(f);
	at = i + 1;
	if (a != &last) last = *a;
	return &last;
fail:
	e = errno;
	close(f);
	errno = e;
	return NULL;
}
struct utmpx *pututxline(const struct utmpx *a) { WHOLE(struct utmpx *, put(a)); }

static void end(void) {
	if (fd >= 0) __close(fd);
	fd = -1;
	at = 0;
}
void setutxent(void) { end(); }
void endutxent(void) { end(); }
