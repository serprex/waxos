#ifndef _SYS_RESOURCE_H
#define _SYS_RESOURCE_H
#include <sys/time.h>
// Priorities & limits aren't here, as waxos has none yet
#define RUSAGE_SELF 0
#define RUSAGE_CHILDREN (-1)
struct rusage { struct timeval ru_utime, ru_stime; };
int getrusage(int, struct rusage *);
#endif
