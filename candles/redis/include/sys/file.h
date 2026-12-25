// flock, for a cluster's config file. A lock of an open file, as POSIX has, does the same
#include <fcntl.h>
#define LOCK_EX 2
#define LOCK_NB 4
#define LOCK_UN 8
static inline int flock(int fd, int how) {
	struct flock l = { .l_type = how & LOCK_UN ? F_UNLCK : F_WRLCK, .l_whence = SEEK_SET };
	return fcntl(fd, how & LOCK_NB ? F_OFD_SETLK : F_OFD_SETLKW, &l);
}
