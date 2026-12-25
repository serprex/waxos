// What XSI's semaphores, message queues & shared memory have in common. Each kind has a list in /dev/shm, & each thing on it a file that starts with a Head
#ifndef _IPC_H
#define _IPC_H
#include "../../posix-c-dev/libc/wax.h"
#include <signal.h>
#include <sys/ipc.h>
#define IDS 256	// the most of a kind
enum { SEM, MSG, SHM };
typedef struct {
	int kind, id, key, uid, gid, cuid, cgid, mode;
	int n;	// how many semaphores, or how many bytes of memory, or 1. 0 once it's removed
	long long ctime;
} Head;
typedef struct { int last, n; struct { int id, key, n; } at[IDS]; } List;

// Those that give an int give an errno, if nothing else is said
void __ipc_begin(sigset_t *old);
int __ipc_end(const sigset_t *old, int e);	// __ret(e)
int __ipc_alive(int pid);	// whether it is
char *__ipc_path(char *b, int kind, int id, const char *what);	// in b, of PATH. what is "" for its own file
enum { PATH = 48 };
void __ipc_give(int f);
int __ipc_put(int f, const void *p, size_t n, long long at);
int __ipc_list(int kind, int flags, List *, int *f);	// takes the list. f is to be given back, as with hold
int __ipc_next(int kind, int id, int *next);	// the first with this id or a later one. ENOENT if there's none, & ENODEV if there never was
int __ipc_hold(int kind, int id, void *p, size_t n, int *f);	// takes it, with up to n bytes of its file at p. EINVAL if it isn't there
int __ipc_change(int f, const void *p, size_t n, const char *what);	// writes n bytes at p, & wakes all who wait for what
int __ipc_wakes(const Head *, const char *what);	// wakes them, & gives whether there were any
int __ipc_queue(const Head *, const char *what, int *w);	// w is for nap, once what was held is given back
int __ipc_nap(int w, int ms, const sigset_t *old, int can);
int __ipc_get(Head *, size_t n, int flags);	// what semget & the like do. Head has kind, key & n, & n bytes from it are a new one's file. Gives its id or -1
int __ipc_remove(int kind, List *, int f, int i);	// the one at i in the list, which f has
int __ipc_rid(int kind, int id);
struct ipc_perm __ipc_perm(const Head *);
void __ipc_set(Head *, const struct ipc_perm *);
#endif
