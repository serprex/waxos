// The terminal. The host only has ICANON, ECHO & ISIG: IEXTEN & IXON go with the first, & all else stays as it is.
// tcsetattr leaves out what can't change, as POSIX has it, so tcgetattr tells what was done
#include "wax.h"
#include <poll.h>
#include <termios.h>
#include <unistd.h>

#define FD(h, fd) int h = __fd(fd); if (h < 0) { errno = EBADF; return -1; }

int tcgetattr(int fd, struct termios *t) {
	FD(h, fd);
	int m[5];
	if (__ret(__wax_ttyget(h, m))) return -1;
	*t = (struct termios){
		ICRNL | (m[0] ? IXON : 0), OPOST, CS8 | CREAD | HUPCL,
		(m[0] ? ICANON | IEXTEN | ECHOE | ECHOK : 0) | (m[1] ? ECHO : 0) | (m[2] ? ISIG : 0),
		{ [VEOF] = 4, [VERASE] = 127, [VINTR] = 3, [VKILL] = 21, [VMIN] = 1, [VQUIT] = 28, [VSTART] = 17, [VSTOP] = 19, [VSUSP] = 26 },
		B38400, B38400
	};
	return 0;
}
int tcsetattr(int fd, int when, const struct termios *t) {
	FD(h, fd);
	if (when != TCSANOW && when != TCSADRAIN && when != TCSAFLUSH) { errno = EINVAL; return -1; }
	if (when == TCSAFLUSH && tcflush(fd, TCIFLUSH)) return -1;
	return __ret(__wax_ttyset(h, (t->c_lflag & ICANON) != 0, (t->c_lflag & ECHO) != 0, (t->c_lflag & ISIG) != 0));
}
int tcgetwinsize(int fd, struct winsize *w) {
	FD(h, fd);
	int m[5];
	if (__ret(__wax_ttyget(h, m))) return -1;
	*w = (struct winsize){ m[3], m[4] };
	return 0;
}

// What's written goes out at once
static int none(int fd, int ok) {
	if (!isatty(fd)) return -1;
	return __ret(ok ? 0 : EINVAL);
}
int tcdrain(int fd) { return none(fd, 1); }
int tcsendbreak(int fd, int n) { (void)n; return none(fd, 1); }
int tcflow(int fd, int how) { return none(fd, how >= TCOOFF && how <= TCION); }
int tcflush(int fd, int which) {
	if (none(fd, which >= TCIFLUSH && which <= TCIOFLUSH)) return -1;
	struct pollfd p = { fd, POLLIN };
	char b[256];
	// drops what was typed
	while (which != TCOFLUSH && poll(&p, 1, 0) == 1 && p.revents & POLLIN && read(fd, b, sizeof b) > 0) ;
	return 0;
}
pid_t tcgetsid(int fd) { return none(fd, 1) ? -1 : getsid(0); }
int tcsetpgrp(int fd, pid_t g) {
	if (none(fd, g > 0)) return -1;
	__wax_front(g);
	return 0;
}

// The speed is only a number here
speed_t cfgetispeed(const struct termios *t) { return t->__in; }
speed_t cfgetospeed(const struct termios *t) { return t->__out; }
int cfsetispeed(struct termios *t, speed_t s) { if (s > B38400) { errno = EINVAL; return -1; } t->__in = s; return 0; }
int cfsetospeed(struct termios *t, speed_t s) { if (s > B38400) { errno = EINVAL; return -1; } t->__out = s; return 0; }
