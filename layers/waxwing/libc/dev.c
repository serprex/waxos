// The screen & sound, for <waxos/screen.h> & <waxos/sound.h>. libc has fds of its own, so programs can't use what os gives as it is
#include "../../posix-c-dev/libc/wax.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <waxos/screen.h>
#include <waxos/sound.h>

WAX(screen)(int, int, int, int *);
WAX(screen_put)(int, const Iovec *, int, int, int, int, int, int);
WAX(screen_info)(int, void *);
WAX(screen_mouse)(int, int);
WAX(sound)(int, int, int, int, int *);
WAX(sound_info)(int, void *);
WAX(sound_go)(int, int);

#define FD(h, fd) int h = __fd(fd); if (h < 0) { errno = EBADF; return -1; }
enum { FLAGS = O_NONBLOCK | O_CLOEXEC | O_CLOFORK };

static int opened(int h, int fl) {
	__dirat[h] = 0;
	int fd = __newfd(h, 0, fl);
	if (fd < 0) __wasi_fd_close(h);
	return fd;
}
int waxos_screen(int w, int h, int fl) {
	int f;
	if (fl & ~FLAGS) { errno = EINVAL; return -1; }
	// it has to know which fds we were given before there's a new one
	__cwd();
	return __ret(__wax_screen(w, h, fl & O_NONBLOCK ? 4 : 0, &f)) ? -1 : opened(f, O_RDWR | (fl & ~O_NONBLOCK));
}
int waxos_screen_put(int fd, const void *p, int x, int y, int w, int h, int stride) {
	FD(f, fd);
	if (w <= 0 || h <= 0) return w < 0 || h < 0 ? errno = EINVAL, -1 : 0;
	long long n = (long long)stride * (h - 1) + w * 4LL;
	if (stride < 0 || n > 0x7fffffff) { errno = EINVAL; return -1; }
	Iovec v = { p, n };
	return __ret(__wax_screen_put(f, &v, 1, x, y, w, h, stride)) ? -1 : 0;
}
int waxos_screen_info(int fd, struct waxos_screen_info *in) {
	FD(f, fd);
	return __ret(__wax_screen_info(f, in)) ? -1 : 0;
}
int waxos_screen_mouse(int fd, int how) {
	FD(f, fd);
	return __ret(__wax_screen_mouse(f, how)) ? -1 : 0;
}
int waxos_sound(int rate, int channels, int room, int fl) {
	int f;
	if (fl & ~FLAGS) { errno = EINVAL; return -1; }
	__cwd();
	return __ret(__wax_sound(rate, channels, room, fl & O_NONBLOCK ? 4 : 0, &f)) ? -1 : opened(f, O_WRONLY | (fl & ~O_NONBLOCK));
}
int waxos_sound_info(int fd, struct waxos_sound_info *in) {
	FD(f, fd);
	return __ret(__wax_sound_info(f, in)) ? -1 : 0;
}
int waxos_sound_go(int fd, int on) {
	FD(f, fd);
	return __ret(__wax_sound_go(f, on)) ? -1 : 0;
}
