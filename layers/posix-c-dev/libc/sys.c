// What system this is, & how full its disk
#include "wax.h"
#include <string.h>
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
