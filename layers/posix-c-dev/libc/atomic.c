// What <stdatomic.h> has as functions, & atomic structs & unions, which c17 calls these for
#include "wax.h"
#include <stdatomic.h>
#include <string.h>

void atomic_thread_fence(memory_order o) { __asm__(void, "atomic.fence"); }
void atomic_signal_fence(memory_order o) { atomic_thread_fence(o); }
_Bool atomic_flag_test_and_set_explicit(volatile atomic_flag *f, memory_order o) { return atomic_exchange(&f->__set, 1); }
_Bool atomic_flag_test_and_set(volatile atomic_flag *f) { return atomic_exchange(&f->__set, 1); }
void atomic_flag_clear_explicit(volatile atomic_flag *f, memory_order o) { f->__set = 0; }
void atomic_flag_clear(volatile atomic_flag *f) { f->__set = 0; }

// One lock for all of them. It's only held for a copy, so who waits just lets others run
static atomic_flag busy;
static void take(void) { while (atomic_flag_test_and_set(&busy)) __wasi_sched_yield(); }
static void give(void) { atomic_flag_clear(&busy); }

void __atomic_copy(int n, void *to, const void *from) {
	take();
	memcpy(to, from, n);
	give();
}
void __atomic_swap(int n, char *a, char *b) {
	take();
	for (; n--; a++, b++) {
		char c = *a;
		*a = *b;
		*b = c;
	}
	give();
}
int __atomic_cas(int n, void *p, void *old, const void *new) {
	take();
	int ok = !memcmp(p, old, n);
	memcpy(ok ? p : old, ok ? new : p, n);
	give();
	return ok;
}
