// Where a program starts & ends
#include "wax.h"
#include <stdlib.h>

char **environ;
_Thread_local int errno;
void (*__flushall)(void), (*__atexits)(void);
int (*__came)(int, int);
int (*__cancel)(int);
void (*__atfork)(int), (*__attached)(int), (*__ending)(void);
_Thread_local int __nocancel;
int (*__take)(Lock *, int);
void (*__give)(Lock *);
Lock __locks[LOCKS];
_Atomic int __threads = 1;
int __main(int, char **);

static char **strings(int n, int bytes, int args) {
	char **p = malloc((n + 1) * sizeof *p), *s = malloc(bytes + 1);
	if (!p || !s) __wasi_proc_exit(127);
	if (args) __wasi_args_get(p, s); else __wasi_environ_get(p, s);
	p[n] = NULL;
	return p;
}

void _start(void) {
	int n, b, argc;
	__wasi_args_sizes_get(&argc, &b);
	char **argv = strings(argc, b, 1);
	__wasi_environ_sizes_get(&n, &b);
	environ = strings(n, b, 0);
	exit(__main(argc, argv));
}

_Noreturn void _Exit(int c) { __wasi_proc_exit(c & 255); __asm__(void, "unreachable"); }
_Noreturn void _exit(int c) { _Exit(c); }
_Noreturn void exit(int c) {
	// only for the first thread to get here. Others wait till it's over
	static Lock over;
	__nocancel++;
	TAKE(&over);
	if (__atexits) __atexits();
	if (__flushall) __flushall();
	_Exit(c);
}

int __ret(int e) {
	if (!e) return 0;
	if (e == ECANCELED && __cancel) __cancel(1);
	errno = e;
	return -1;
}
