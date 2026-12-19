#ifndef _SYS_WAIT_H
#define _SYS_WAIT_H
#include <sys/types.h>
#define WNOHANG 1
#define WUNTRACED 2
// A command ended by a signal gives 128 & the signal as its status, so nothing here says it was one
#define WIFEXITED(s) (((s) & 127) == 0)
#define WEXITSTATUS(s) ((s) >> 8 & 255)
#define WIFSIGNALED(s) (((s) & 127) != 0)
#define WTERMSIG(s) ((s) & 127)
#define WIFSTOPPED(s) 0
#define WSTOPSIG(s) 0
pid_t wait(int *), waitpid(pid_t, int *, int);
#endif
