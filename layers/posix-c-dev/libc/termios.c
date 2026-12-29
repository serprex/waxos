// Terminals. The host has ICANON, ECHO, ISIG, TOSTOP & c_cc: IEXTEN & IXON go with the first, & all else stays as it is.
// tcsetattr leaves out what can't change, as POSIX has it, so tcgetattr tells what was done
#include "wax.h"
#include <poll.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

#define FD(h, fd) int h = __fd(fd); if (h < 0) { errno = EBADF; return -1; }

// what waxos.ttyget gives, see op_ttyget in layers/os/os.wa
typedef struct { int lines, echo, sigs, rows, cols, tostop; cc_t cc[NCCS + 1]; } Modes;

int tcgetattr(int fd, struct termios *t) {
	FD(h, fd);
	Modes m;
	if (__ret(__wax_ttyget(h, &m))) return -1;
	*t = (struct termios){
		ICRNL | (m.lines ? IXON : 0), OPOST, CS8 | CREAD | HUPCL,
		(m.lines ? ICANON | IEXTEN | ECHOE | ECHOK : 0) | (m.echo ? ECHO : 0) | (m.sigs ? ISIG : 0) | (m.tostop ? TOSTOP : 0),
		{ 0 }, B38400, B38400
	};
	memcpy(t->c_cc, m.cc, NCCS);
	return 0;
}
int tcsetattr(int fd, int when, const struct termios *t) {
	FD(h, fd);
	if (when != TCSANOW && when != TCSADRAIN && when != TCSAFLUSH) { errno = EINVAL; return -1; }
	if (when == TCSAFLUSH && tcflush(fd, TCIFLUSH)) return -1;
	int e, l = t->c_lflag;
	Modes m = { l & ICANON, l & ECHO, l & ISIG, 0, 0, l & TOSTOP };
	memcpy(m.cc, t->c_cc, NCCS);
	WAIT(e, 1, __wax_ttyset(h, &m));
	return __ret(e);
}
int tcgetwinsize(int fd, struct winsize *w) {
	FD(h, fd);
	Modes m;
	if (__ret(__wax_ttyget(h, &m))) return -1;
	*w = (struct winsize){ m.rows, m.cols };
	return 0;
}

int tcsetwinsize(int fd, const struct winsize *w) {
	FD(h, fd);
	int e;
	WAIT(e, 1, __wax_ttysize(h, w->ws_row, w->ws_col));
	return __ret(e);
}

// What's written goes out at once
static int none(int fd, int ok) {
	if (!isatty(fd)) return -1;
	return __ret(ok ? 0 : EINVAL);
}
// The same for those that stop us when we aren't in front, by TTOU
static int may(int fd, int ok) {
	int e;
	if (none(fd, ok)) return -1;
	WAIT(e, 1, __wax_ttymay(__fd(fd)));
	return __ret(e);
}
int tcdrain(int fd) {
	if (__cancel) __cancel(1);
	return may(fd, 1);
}
int tcsendbreak(int fd, int n) { (void)n; return may(fd, 1); }
int tcflow(int fd, int how) { return may(fd, how >= TCOOFF && how <= TCION); }
int tcflush(int fd, int which) {
	if (may(fd, which >= TCIFLUSH && which <= TCIOFLUSH)) return -1;
	struct pollfd p = { fd, POLLIN };
	char b[256];
	// drops what was typed
	while (which != TCOFLUSH && poll(&p, 1, 0) == 1 && p.revents & POLLIN && read(fd, b, sizeof b) > 0) ;
	return 0;
}
// Only its own session can ask about a terminal. Puts at g our group, our session, & the group in front
static int ours(int fd, int *g) {
	int i[3];
	if (none(fd, 1)) return -1;
	if (__wax_ttyinfo(__fd(fd), i) || __wax_pgrp(0, g) || g[1] != i[1]) return __ret(ENOTTY);
	g[2] = i[2];
	return 0;
}
pid_t tcgetsid(int fd) { int g[3]; return ours(fd, g) ? -1 : g[1]; }
// With none in front all may read, so it's as if we were
pid_t tcgetpgrp(int fd) { int g[3]; return ours(fd, g) ? -1 : g[2] ? g[2] : g[0]; }
int tcsetpgrp(int fd, pid_t g) {
	int m[3];
	if (none(fd, g > 0) || ours(fd, m) || may(fd, 1)) return -1;
	if (g != m[0] && __wax_kill(-g, 0)) return __ret(EPERM);
	__wax_front(g);
	return 0;
}

// The speed is only a number here
speed_t cfgetispeed(const struct termios *t) { return t->__in; }
speed_t cfgetospeed(const struct termios *t) { return t->__out; }
int cfsetispeed(struct termios *t, speed_t s) { if (s > B38400) { errno = EINVAL; return -1; } t->__in = s; return 0; }
int cfsetospeed(struct termios *t, speed_t s) { if (s > B38400) { errno = EINVAL; return -1; } t->__out = s; return 0; }
