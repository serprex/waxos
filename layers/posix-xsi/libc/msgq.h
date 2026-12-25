// XSI's message queues as msgq.c keeps them, for ipcs too
#include "ipc.h"
typedef struct {
	Head h;
	int num, bytes, most;	// messages, their bytes, & how many bytes there can be
	int sent, got;	// pids
	long long stime, rtime;
} Queue;
// The messages come next in the file, the oldest first. Each has this before its bytes
typedef struct { int type, n; } Msg;
// The queue with this id. waits: 1 if a thread waits to send, + 2 if one does to receive
int __msgq(int id, Queue *, int *waits);
