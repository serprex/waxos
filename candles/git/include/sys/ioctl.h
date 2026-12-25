// What's asked with ioctl is the window's size, which POSIX has a call for
#include <termios.h>
#define TIOCGWINSZ 0
#define ioctl(fd, what, size) tcgetwinsize(fd, size)
