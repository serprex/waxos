// XSI's sets of semaphores as semset.c keeps them, for ipcs too
#include "ipc.h"
#define SEMS 256	// the most in a set
#define RECS 256	// & of the records in one
enum { UNDO, MORE, ZERO };
typedef struct {
	Head h;
	long long otime;
	struct { int val, pid; } sem[SEMS];
	// UNDO: what's added once the process ended. MORE & ZERO: a thread of it waits for more than there is, or for 0
	int nrec;
	struct { int pid, sem, what, add; } rec[RECS];
} Set;
// The set with this id
int __semset(int id, Set *);
