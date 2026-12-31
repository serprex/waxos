// Starts threads, & has the locks for when there are any
#include "wax.h"
#include <stdatomic.h>
#include <stdio.h>

int __thread_start(void (*f)(void *), void *x, void *sp, void *low, void *tls, int *id); // in thread.wa

// A lock's state: 0 free, 1 taken, 2 taken & others may wait. Each thread has its own errno, so that's who has it.
// It can be taken again by who has it. Without wait it may give 0
static int take1(Lock *l, int wait) {
	int no = 0;
	if (l->by == &errno) { l->deep++; return 1; }
	if (!atomic_compare_exchange_strong(&l->state, &no, 1)) {
		if (!wait) return 0;
		// most are only taken for a moment
		for (int i = 0; i < 200 && l->state; i++);
		no = 0;
		if (!atomic_compare_exchange_strong(&l->state, &no, 1))
			while (atomic_exchange(&l->state, 2)) __wax_thread_wait32(&l->state, 2, 0);
	}
	l->by = &errno;
	return 1;
}
static int take(Lock *l, int wait) {
	int r = take1(l, wait);
	__nocancel += r;
	return r;
}
static void give(Lock *l) {
	__nocancel--;
	if (l->deep) { l->deep--; return; }
	l->by = NULL;
	if (atomic_exchange(&l->state, 0) == 2) WAKE(&l->state, 1);
}

// What each new thread does first, once dlopen was called. That can be while it starts, so it looks for itself
void (*__threadown)(void);
typedef struct { void (*f)(void *); void *x; } Start;
static void started(void *p) {
	Start s = *(Start *)p;
	if (__threadown) __threadown();
	s.f(s.x);
}

// The stack goes from sp down to low
int __thread_new(void (*f)(void *), void *x, void *sp, void *low, void *tls, int *id) {
	if (!__take) {
		// this sets itself up when it's first used
		__cwd();
		__take = take;
		__give = give;
	}
	Start *s = (Start *)((char *)sp - 16);
	*s = (Start){ f, x };
	return __thread_start(started, s, s, low, tls, id);
}

// A program with one thread can have these before it makes others. A FILE starts with its lock
// While it only has these it can be cancelled
void flockfile(FILE *f) { take((Lock *)f, 1); __nocancel--; }
int ftrylockfile(FILE *f) {
	int r = take((Lock *)f, 0);
	__nocancel -= r;
	return !r;
}
void funlockfile(FILE *f) { __nocancel++; give((Lock *)f); }
