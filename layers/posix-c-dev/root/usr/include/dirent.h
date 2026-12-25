#ifndef _DIRENT_H
#define _DIRENT_H
#include <sys/types.h>
typedef struct __dir DIR;
typedef unsigned short reclen_t;
// d_type has WASI's numbers, which have none for a fifo
#define DT_UNKNOWN 0
#define DT_BLK 1
#define DT_CHR 2
#define DT_DIR 3
#define DT_REG 4
#define DT_SOCK 6
#define DT_LNK 7
#define DT_FIFO 8
#define DT_FORCE_TYPE 1
struct dirent { ino_t d_ino; unsigned char d_type; char d_name[256]; };
struct posix_dent { ino_t d_ino; reclen_t d_reclen; unsigned char d_type; char d_name[]; };
DIR *opendir(const char *), *fdopendir(int);
struct dirent *readdir(DIR *);
int readdir_r(DIR *restrict, struct dirent *restrict, struct dirent **restrict);
int closedir(DIR *), dirfd(DIR *);
void rewinddir(DIR *);
ssize_t posix_getdents(int, void *, size_t, int);
int alphasort(const struct dirent **, const struct dirent **);
int scandir(const char *, struct dirent ***, int (*)(const struct dirent *), int (*)(const struct dirent **, const struct dirent **));
#ifdef _XOPEN_SOURCE
long telldir(DIR *);
void seekdir(DIR *, long);
#endif
#endif
