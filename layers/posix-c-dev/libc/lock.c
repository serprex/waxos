// fcntl's file locks. The host has them. A program's own go when it closes any fd of the file
#include "wax.h"
#include <fcntl.h>
#include <unistd.h>

int __lock(int fd, int h, int cmd, struct flock *l) {
	struct { int what, pid; long long from, n; } k = { l->l_type };
	int open = cmd >= F_OFD_GETLK, how = cmd - (open ? F_OFD_GETLK : F_GETLK), e = EINVAL;
	if ((l->l_type != F_RDLCK && l->l_type != F_WRLCK && (l->l_type != F_UNLCK || !how)) || (open && l->l_pid)) return __ret(e);
	if (l->l_whence == SEEK_CUR) k.from = lseek(fd, 0, SEEK_CUR);
	else if (l->l_whence == SEEK_END) {
		// the host's own call, to leave the place in the file alone
		long long b[8];
		if ((e = __wasi_fd_filestat_get(h, b))) return __ret(e);
		k.from = b[4];
	} else if (l->l_whence != SEEK_SET) return __ret(e);
	k.from += l->l_start;
	k.n = l->l_len;
	if (k.n < 0) { k.from += k.n; k.n = -k.n; }
	if (k.from < 0) return __ret(EINVAL);
	if (cmd == F_SETLKW || cmd == F_OFD_SETLKW) POINT(e, 1, __wax_lock(h, how + open * 4, &k));
	else WAIT(e, 1, __wax_lock(h, how + open * 4, &k));
	if (e || how) return __ret(e);
	l->l_type = k.what;
	if (k.what == F_UNLCK) return 0;
	l->l_whence = SEEK_SET;
	l->l_start = k.from;
	l->l_len = k.n;
	l->l_pid = k.pid;
	return 0;
}
