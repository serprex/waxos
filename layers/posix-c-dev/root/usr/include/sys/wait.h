#ifndef _SYS_WAIT_H
#define _SYS_WAIT_H
#include <signal.h>
#define WNOHANG 1
#define WUNTRACED 2
#define WSTOPPED 2
#define WEXITED 4
#define WCONTINUED 8
#define WNOWAIT 16
// A command ended by a signal gives 128 & the signal as its status, so nothing here says it was one
#define WIFEXITED(s) (((s) & 127) == 0)
#define WEXITSTATUS(s) ((s) >> 8 & 255)
#define WIFSIGNALED(s) (((s) & 127) != 0 && ((s) & 127) != 127)
#define WTERMSIG(s) ((s) & 127)
#define WIFSTOPPED(s) (((s) & 127) == 127)
#define WIFCONTINUED(s) 0
#define WSTOPSIG(s) ((s) >> 8 & 255)
typedef enum { P_ALL, P_PID, P_PGID } idtype_t;
int waitid(idtype_t, id_t, siginfo_t *, int);
pid_t wait(int *), waitpid(pid_t, int *, int);
#endif
