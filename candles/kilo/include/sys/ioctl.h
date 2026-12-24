// Not in POSIX. Kilo only asks it for the terminal's size, which POSIX has as tcgetwinsize
#include <termios.h>
#define TIOCGWINSZ 0
#define ioctl(fd, req, size) ((void)(req), tcgetwinsize(fd, size))
