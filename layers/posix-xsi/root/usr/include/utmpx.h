#ifndef _UTMPX_H
#define _UTMPX_H
#include <sys/time.h>
#define EMPTY 0
#define BOOT_TIME 1
#define OLD_TIME 2
#define NEW_TIME 3
#define USER_PROCESS 4
#define INIT_PROCESS 5
#define LOGIN_PROCESS 6
#define DEAD_PROCESS 7
struct utmpx {
	char ut_user[32], ut_id[4], ut_line[32];
	pid_t ut_pid;
	short ut_type;
	struct timeval ut_tv;
};
void endutxent(void), setutxent(void);
struct utmpx *getutxent(void), *getutxid(const struct utmpx *), *getutxline(const struct utmpx *), *pututxline(const struct utmpx *);
#endif
