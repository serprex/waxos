#ifndef _DIRENT_H
#define _DIRENT_H
#include <sys/types.h>
typedef struct __dir DIR;
struct dirent { ino_t d_ino; unsigned char d_type; char d_name[256]; };
DIR *opendir(const char *);
struct dirent *readdir(DIR *);
int closedir(DIR *);
void rewinddir(DIR *);
#endif
