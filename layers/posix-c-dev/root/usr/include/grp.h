#ifndef _GRP_H
#define _GRP_H
#include <sys/types.h>
struct group { char *gr_name, *gr_passwd; gid_t gr_gid; char **gr_mem; };
struct group *getgrnam(const char *), *getgrgid(gid_t), *getgrent(void);
int getgrnam_r(const char *, struct group *, char *, size_t, struct group **), getgrgid_r(gid_t, struct group *, char *, size_t, struct group **);
void setgrent(void), endgrent(void);
#endif
