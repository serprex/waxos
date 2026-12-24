// A DIR, for dir.c, & XSI's telldir & seekdir
#include <dirent.h>
struct __dir { int fd; long long next; int at, len; struct dirent e; char b[8192]; };
