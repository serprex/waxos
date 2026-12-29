// What system this is, how full its disk, & what a process may use
#include "wax.h"
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/utsname.h>

// as uname in layers/posix/user
int uname(struct utsname *u) {
	*u = (struct utsname){ "waxos", "waxos", "0.1", "1", "x86_64" };
	return 0;
}
int statvfs(const char *restrict p, struct statvfs *restrict o) {
	unsigned long long v[6];
	struct stat st;
	if (stat(p, &st) || __ret(__wax_statvfs(p, strlen(p), v))) return -1;
	*o = (struct statvfs){ v[0], v[0], v[1], v[2], v[3], v[4], v[5], v[5], st.st_dev, 0, 255 };
	return 0;
}
// The host only takes a path, but waxos has just one file system
int fstatvfs(int fd, struct statvfs *o) {
	struct stat st;
	return fstat(fd, &st) ? -1 : statvfs("/", o);
}
// RLIMIT_ are the system's numbers, LM_ in layers/os/layout.wa
int getrlimit(int k, struct rlimit *l) { return __ret(__wax_limit(k, 0, l)); }
int setrlimit(int k, const struct rlimit *l) { return __ret(__wax_limit(k, 1, (void *)l)); }
