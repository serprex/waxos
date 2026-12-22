#ifndef _TERMIOS_H
#define _TERMIOS_H
#include <sys/types.h>
typedef unsigned char cc_t;
typedef unsigned speed_t, tcflag_t;
#define NCCS 11
#define VEOF 0
#define VEOL 1
#define VERASE 2
#define VINTR 3
#define VKILL 4
#define VMIN 5
#define VQUIT 6
#define VSTART 7
#define VSTOP 8
#define VSUSP 9
#define VTIME 10
struct termios { tcflag_t c_iflag, c_oflag, c_cflag, c_lflag; cc_t c_cc[NCCS]; speed_t __in, __out; };
struct winsize { unsigned short ws_row, ws_col; };
#define BRKINT 1
#define ICRNL 2
#define IGNBRK 4
#define IGNCR 010
#define IGNPAR 020
#define INLCR 040
#define INPCK 0100
#define ISTRIP 0200
#define IXANY 0400
#define IXOFF 01000
#define IXON 02000
#define PARMRK 04000
#define OPOST 1
#define CSIZE 3
#define CS5 0
#define CS6 1
#define CS7 2
#define CS8 3
#define CSTOPB 4
#define CREAD 010
#define PARENB 020
#define PARODD 040
#define HUPCL 0100
#define CLOCAL 0200
#define ECHO 1
#define ECHOE 2
#define ECHOK 4
#define ECHONL 010
#define ICANON 020
#define IEXTEN 040
#define ISIG 0100
#define NOFLSH 0200
#define TOSTOP 0400
#define B0 0
#define B50 1
#define B75 2
#define B110 3
#define B134 4
#define B150 5
#define B200 6
#define B300 7
#define B600 8
#define B1200 9
#define B1800 10
#define B2400 11
#define B4800 12
#define B9600 13
#define B19200 14
#define B38400 15
#define TCSANOW 0
#define TCSADRAIN 1
#define TCSAFLUSH 2
#define TCIFLUSH 0
#define TCOFLUSH 1
#define TCIOFLUSH 2
#define TCOOFF 0
#define TCOON 1
#define TCIOFF 2
#define TCION 3
speed_t cfgetispeed(const struct termios *), cfgetospeed(const struct termios *);
int cfsetispeed(struct termios *, speed_t), cfsetospeed(struct termios *, speed_t);
int tcgetattr(int, struct termios *), tcsetattr(int, int, const struct termios *), tcgetwinsize(int, struct winsize *), tcsetwinsize(int, const struct winsize *);
int tcdrain(int), tcflow(int, int), tcflush(int, int), tcsendbreak(int, int);
pid_t tcgetsid(int);
#endif
