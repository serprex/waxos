// XSI's shared memory as shmseg.c keeps it, for ipcs too
#include "ipc.h"
#define PROCS 256	// the most that can have one attached
typedef struct {
	Head h;
	int made, last;	// pids
	long long atime, dtime;
	int nproc;
	struct { int pid, n; } proc[PROCS];	// n: how often it has it attached
} Segment;
// The segment with this id
int __shmseg(int id, Segment *);
