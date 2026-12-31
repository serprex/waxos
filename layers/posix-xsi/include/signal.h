#ifdef _XOPEN_SOURCE
// nothing here sends these but kill
#define SIGVTALRM 26
#define SIGSYS 31
#define TRAP_BRKPT 1
#define TRAP_TRACE 2
int killpg(pid_t, int);
#endif
