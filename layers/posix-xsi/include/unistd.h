#define _POSIX2_CHAR_TERM 202405L
#define _POSIX2_UPE 202405L
#ifdef _XOPEN_SOURCE
#define F_ULOCK 0
#define F_LOCK 1
#define F_TLOCK 2
#define F_TEST 3
int lockf(int, int, off_t);
long gethostid(void);
int nice(int);
int getresuid(uid_t *restrict, uid_t *restrict, uid_t *restrict), getresgid(gid_t *restrict, gid_t *restrict, gid_t *restrict);
void swab(const void *restrict, void *restrict, ssize_t), sync(void);
#endif
