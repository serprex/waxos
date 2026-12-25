// Not in POSIX, which has a call for the only thing this is used for
#include <termios.h>
#define TIOCGWINSZ 0
#define ioctl(fd, req, ws) tcgetwinsize(fd, ws)
