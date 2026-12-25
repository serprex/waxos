// Threads, & what they wait for each other with. What starts them is in thread.c
#include "wax.h"
#include <limits.h>
#include <pthread.h>
#include <semaphore.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

WAX(thread_exit)(_Atomic int *);
WAX(thread_self)(void);
int __thread_new(void (*f)(void *), void *x, void *sp, void *low, void *tls, int *id);
extern char __tls_image[], __tls_filled[], __tls_size[], __tls_align[];

enum { DIED = 2, LOST }; // __robust, once its owner ended, & if nobody made it right after that

struct __pthread {
	_Atomic int live;       // the host makes it 0 once the thread is gone. Only then can its memory be freed
	int id, over, detached; // over: nothing of the program's runs in it any more
	_Atomic int cancelled;
	int nocancel, type, ending; // as pthread_setcancelstate & pthread_setcanceltype say. ending: pthread_exit has begun
	void *(*f)(void *), *x, *result;
	void *mem;              // all it has: its stack, thread-local data & this
	struct __pthread *next;  // in gone
	struct __cleanup *cleanup;
	pthread_mutex_t *robust; // those it has
	struct { unsigned made; void *v; } keys[PTHREAD_KEYS_MAX];
};
static struct __pthread first = { 1 };
static _Thread_local struct __pthread *me;
static Lock listlock; // for gone & keys
static struct __pthread *gone; // detached ones that ended. The next pthread_create frees them
static struct { unsigned made; void (*f)(void *); } keys[PTHREAD_KEYS_MAX]; // made is odd while it's used, & never the same again

pthread_t pthread_self(void) { return me ? me : &first; }
int pthread_equal(pthread_t a, pthread_t b) { return a == b; }

// Waits while the int at a is v, until a time or for good with 0. Gives 0, EAGAIN if it wasn't v, ETIMEDOUT, or EINTR after a signal's handler
static int await(_Atomic int *a, int v, long long until) {
	int e;
	WAIT(e, 1, __wax_thread_wait(a, v, until));
	return e;
}
// The same, but gives ECANCELED when the thread is to end
static int point(_Atomic int *a, int v, long long until) {
	int e;
	POINT(e, 1, __wax_thread_wait(a, v, until));
	return e;
}
// t by clock c as await wants it. Gives an errno
static int time_of(clockid_t c, const struct timespec *t, long long *at) {
	if ((c != CLOCK_REALTIME && c != CLOCK_MONOTONIC) || t->tv_nsec < 0 || t->tv_nsec > 999999999) return EINVAL;
	*at = t->tv_sec < 0 ? 0 : t->tv_sec > 4000000000 ? 4000000000000000000 : t->tv_sec * 1000000000 + t->tv_nsec;
	if (c == CLOCK_REALTIME) *at += __now(CLOCK_MONOTONIC) - __now(CLOCK_REALTIME);
	if (*at <= 0) *at = 1;
	return 0;
}

// Threads

static void run(void *x) {
	me = x;
	pthread_exit(me->f(me->x));
}
int pthread_create(pthread_t *restrict p, const pthread_attr_t *restrict a, void *(*f)(void *), void *restrict x) {
	unsigned size = a && a->__size ? a->__size : 65536, own = (unsigned)__tls_size, align = (unsigned)__tls_align;
	struct __pthread *t, *old = NULL;
	TAKE(&listlock);
	for (struct __pthread **q = &gone; (t = *q); )
		if (t->live) q = &t->next;
		else { *q = t->next; t->next = old; old = t; }
	GIVE(&listlock);
	while ((t = old)) { old = t->next; free(t->mem); }

	int mine = !(a && a->__stack);
	if (align < 16) align = 16;
	if (size > INT_MAX) return EAGAIN;
	char *mem = malloc((mine ? size : 0) + own + sizeof *t + 2 * align), *sp, *tls;
	if (!mem) return EAGAIN;
	sp = mine ? mem + size : (char *)a->__stack + size;
	tls = (char *)(((unsigned)(mine ? sp : mem) + align - 1) & -align);
	memset(tls, 0, own);
	memcpy(tls, __tls_image, (unsigned)__tls_filled);
	t = (struct __pthread *)(((unsigned)tls + own + 7) & -8u);
	memset(t, 0, sizeof *t);
	t->live = 1;
	t->f = f;
	t->x = x;
	t->mem = mem;
	t->detached = a && a->__detached;
	// others may need its number, which fork changes
	pthread_self()->id = __wax_thread_self();
	*p = t;
	__threads++;
	int e = __thread_new(run, t, (void *)((unsigned)sp & -16u), mine ? mem : a->__stack, tls, &t->id);
	if (e) { __threads--; free(mem); }
	return e == ENOMEM ? EAGAIN : e;
}
static void unlock(pthread_mutex_t *);
_Noreturn void pthread_exit(void *result) {
	struct __pthread *t = pthread_self();
	t->ending = 1;
	while (t->cleanup) __cleanup_pop(1);
	for (int again = 1, n = 0; again && n < PTHREAD_DESTRUCTOR_ITERATIONS; n++) {
		again = 0;
		for (int i = 0; i < PTHREAD_KEYS_MAX; i++) {
			void *v = t->keys[i].v, (*f)(void *) = NULL;
			if (!v) continue;
			t->keys[i].v = NULL;
			TAKE(&listlock);
			if (keys[i].made == t->keys[i].made) f = keys[i].f;
			GIVE(&listlock);
			if (f) { f(v); again = 1; }
		}
	}
	for (pthread_mutex_t *m; (m = t->robust); ) {
		t->robust = m->__next;
		m->__robust = DIED;
		unlock(m);
	}
	if (--__threads == 0) exit(0);
	TAKE(&listlock);
	t->result = result;
	t->over = 1;
	if (t->detached) { t->next = gone; gone = t; }
	GIVE(&listlock);
	__wax_thread_exit(&t->live);
	__asm__(void, "unreachable");
}
int pthread_join(pthread_t t, void **result) {
	if (t == pthread_self()) return EDEADLK;
	if (t->detached) return EINVAL;
	pthread_testcancel();
	while (t->live) if (point(&t->live, 1, 0) == ECANCELED) pthread_testcancel();
	if (result) *result = t->result;
	free(t->mem);
	return 0;
}
int pthread_detach(pthread_t t) {
	TAKE(&listlock);
	int e = t->detached ? EINVAL : 0;
	t->detached = 1;
	if (!e && t->over) { t->next = gone; gone = t; }
	GIVE(&listlock);
	return e;
}
// Cancel. cancelled is looked at before a call that can wait, & a wait that has begun ends by thread_kill. If it hasn't yet, it ends at once

static int cancel(int act) {
	struct __pthread *t = pthread_self();
	if (!t->cancelled || t->nocancel || t->ending || __nocancel) return 0;
	if (act) pthread_exit(PTHREAD_CANCELED);
	return 1;
}
void pthread_testcancel(void) { cancel(1); }
int pthread_cancel(pthread_t t) {
	__watch();
	__cancel = cancel;
	t->cancelled = 1;
	if (t != pthread_self()) __wax_thread_kill(t->id, -1);
	else if (t->type == PTHREAD_CANCEL_ASYNCHRONOUS) cancel(1);
	return 0;
}
int pthread_setcancelstate(int n, int *old) {
	struct __pthread *t = pthread_self();
	if (n != PTHREAD_CANCEL_ENABLE && n != PTHREAD_CANCEL_DISABLE) return EINVAL;
	if (old) *old = t->nocancel;
	t->nocancel = n;
	if (t->type == PTHREAD_CANCEL_ASYNCHRONOUS) cancel(1);
	return 0;
}
int pthread_setcanceltype(int n, int *old) {
	struct __pthread *t = pthread_self();
	if (n != PTHREAD_CANCEL_DEFERRED && n != PTHREAD_CANCEL_ASYNCHRONOUS) return EINVAL;
	if (old) *old = t->type;
	t->type = n;
	if (n == PTHREAD_CANCEL_ASYNCHRONOUS) cancel(1);
	return 0;
}

int pthread_kill(pthread_t t, int s) {
	int self = t == pthread_self(), e = s < 0 ? EINVAL : __wax_thread_kill(self ? 0 : t->id, s);
	if (self && __came) __came(0, 1);
	// one that ended can still be named till it's joined
	return e == ESRCH ? 0 : e;
}

// What pthread_atfork was given, the newest first
static struct Fork { void (*f[3])(void); struct Fork *older, *newer; } *forks, *oldest;
static void atfork(int when) {
	for (struct Fork *k = when ? oldest : forks; k; k = when ? k->newer : k->older) if (k->f[when]) k->f[when]();
}
int pthread_atfork(void (*before)(void), void (*parent)(void), void (*child)(void)) {
	struct Fork *k = malloc(sizeof *k);
	if (!k) return ENOMEM;
	*k = (struct Fork){ { before, parent, child } };
	TAKE(&listlock);
	k->older = forks;
	if (forks) forks->newer = k;
	else oldest = k;
	forks = k;
	GIVE(&listlock);
	__atfork = atfork;
	return 0;
}

int sched_yield(void) { return __ret(__wasi_sched_yield()); }

void __cleanup_push(struct __cleanup *c) {
	struct __pthread *t = pthread_self();
	c->next = t->cleanup;
	t->cleanup = c;
}
void __cleanup_pop(int runs) {
	struct __pthread *t = pthread_self();
	struct __cleanup *c = t->cleanup;
	t->cleanup = c->next;
	if (runs) c->f(c->x);
}

// 0 not done, 1 being done, 2 the same & others may wait, 3 done
static void undo(void *o) {
	if (atomic_exchange(&((pthread_once_t *)o)->__state, 0) == 2) __wax_thread_wake(&((pthread_once_t *)o)->__state, -1);
}
int pthread_once(pthread_once_t *o, void (*f)(void)) {
	for (int s; (s = o->__state) != 3; ) {
		if (!s) {
			if (!atomic_compare_exchange_strong(&o->__state, &s, 1)) continue;
			// if it's cancelled another one does it
			pthread_cleanup_push(undo, o);
			f();
			pthread_cleanup_pop(0);
			if (atomic_exchange(&o->__state, 3) == 2) __wax_thread_wake(&o->__state, -1);
		} else if (s == 2 || atomic_compare_exchange_strong(&o->__state, &s, 2)) await(&o->__state, 2, 0);
	}
	return 0;
}

int pthread_attr_init(pthread_attr_t *a) {
	*a = (pthread_attr_t){ .__size = 65536 };
	return 0;
}
int pthread_attr_destroy(pthread_attr_t *a) { return 0; }
int pthread_attr_getdetachstate(const pthread_attr_t *restrict a, int *restrict d) { *d = a->__detached; return 0; }
int pthread_attr_setdetachstate(pthread_attr_t *a, int d) {
	if (d != PTHREAD_CREATE_JOINABLE && d != PTHREAD_CREATE_DETACHED) return EINVAL;
	a->__detached = d;
	return 0;
}
// It's only remembered: wasm has no pages that can't be used
int pthread_attr_getguardsize(const pthread_attr_t *restrict a, size_t *restrict n) { *n = a->__guard; return 0; }
int pthread_attr_setguardsize(pthread_attr_t *a, size_t n) { a->__guard = n; return 0; }
int pthread_attr_getschedparam(const pthread_attr_t *restrict a, struct sched_param *restrict p) { p->sched_priority = a->__prio; return 0; }
int pthread_attr_setschedparam(pthread_attr_t *restrict a, const struct sched_param *restrict p) {
	if (p->sched_priority) return ENOTSUP;
	return 0;
}
int pthread_attr_getstacksize(const pthread_attr_t *restrict a, size_t *restrict n) { *n = a->__size; return 0; }
int pthread_attr_setstacksize(pthread_attr_t *a, size_t n) {
	if (n < PTHREAD_STACK_MIN) return EINVAL;
	a->__size = n;
	return 0;
}
int pthread_attr_getstack(const pthread_attr_t *restrict a, void **restrict p, size_t *restrict n) {
	*p = a->__stack;
	*n = a->__size;
	return 0;
}
int pthread_attr_setstack(pthread_attr_t *a, void *p, size_t n) {
	if ((unsigned)p & 15 || n & 15) return EINVAL;
	int e = pthread_attr_setstacksize(a, n);
	if (!e) a->__stack = p;
	return e;
}

// Data of a thread by key

int pthread_key_create(pthread_key_t *k, void (*f)(void *)) {
	int i = 0;
	TAKE(&listlock);
	while (i < PTHREAD_KEYS_MAX && keys[i].made & 1) i++;
	if (i < PTHREAD_KEYS_MAX) { keys[i].made++; keys[i].f = f; }
	GIVE(&listlock);
	if (i == PTHREAD_KEYS_MAX) return EAGAIN;
	*k = i;
	return 0;
}
int pthread_key_delete(pthread_key_t k) {
	if (k >= PTHREAD_KEYS_MAX || !(keys[k].made & 1)) return EINVAL;
	TAKE(&listlock);
	keys[k].made++;
	GIVE(&listlock);
	return 0;
}
void *pthread_getspecific(pthread_key_t k) {
	struct __pthread *t = pthread_self();
	return k < PTHREAD_KEYS_MAX && t->keys[k].made == keys[k].made ? t->keys[k].v : NULL;
}
int pthread_setspecific(pthread_key_t k, const void *v) {
	if (k >= PTHREAD_KEYS_MAX || !(keys[k].made & 1)) return EINVAL;
	struct __pthread *t = pthread_self();
	t->keys[k].made = keys[k].made;
	t->keys[k].v = (void *)v;
	return 0;
}

// Mutexes

static int lock(pthread_mutex_t *m, long long until) {
	int no = 0;
	if (atomic_compare_exchange_strong(&m->__state, &no, 1)) return 0;
	for (int i = 0; i < 200 && m->__state; i++);
	no = 0;
	if (atomic_compare_exchange_strong(&m->__state, &no, 1)) return 0;
	while (atomic_exchange(&m->__state, 2))
		if (await(&m->__state, 2, until) == ETIMEDOUT) return ETIMEDOUT;
	return 0;
}
static void unlock(pthread_mutex_t *m) {
	m->__by = NULL;
	if (atomic_exchange(&m->__state, 0) == 2) __wax_thread_wake(&m->__state, 1);
}
// whether this thread has it already. *e is what to give then
static int have(pthread_mutex_t *m, int *e) {
	if (m->__type == PTHREAD_MUTEX_NORMAL || m->__by != pthread_self()) return 0;
	*e = m->__type != PTHREAD_MUTEX_RECURSIVE ? EDEADLK : m->__deep == INT_MAX ? EAGAIN : 0;
	if (!*e) m->__deep++;
	return 1;
}
// it's this thread's now
static int got(pthread_mutex_t *m) {
	if (m->__robust == LOST) { unlock(m); return ENOTRECOVERABLE; }
	struct __pthread *t = pthread_self();
	m->__by = t;
	if (!m->__robust) return 0;
	// who had it ended while it was taken more than once
	m->__deep = 0;
	m->__next = t->robust;
	t->robust = m;
	return m->__robust == DIED ? EOWNERDEAD : 0;
}
int pthread_mutex_lock(pthread_mutex_t *m) {
	int e;
	if (have(m, &e)) return e;
	lock(m, 0);
	return got(m);
}
int pthread_mutex_trylock(pthread_mutex_t *m) {
	int e, no = 0;
	if (have(m, &e)) return e == EDEADLK ? EBUSY : e;
	return atomic_compare_exchange_strong(&m->__state, &no, 1) ? got(m) : EBUSY;
}
int pthread_mutex_clocklock(pthread_mutex_t *restrict m, clockid_t c, const struct timespec *restrict t) {
	int e = pthread_mutex_trylock(m);
	long long at;
	// a time that makes no sense only matters if it has to wait
	if (e != EBUSY) return e;
	if (have(m, &e) || (e = time_of(c, t, &at)) || (e = lock(m, at))) return e;
	return got(m);
}
int pthread_mutex_timedlock(pthread_mutex_t *restrict m, const struct timespec *restrict t) { return pthread_mutex_clocklock(m, CLOCK_REALTIME, t); }
int pthread_mutex_unlock(pthread_mutex_t *m) {
	struct __pthread *t = pthread_self();
	if ((m->__type || m->__robust) && m->__by != t) return EPERM;
	if (m->__deep) { m->__deep--; return 0; }
	if (m->__robust) {
		pthread_mutex_t **p = &t->robust;
		while (*p != m) p = &(*p)->__next;
		*p = m->__next;
		// who waits finds out one after the other, as each gives it back
		if (m->__robust == DIED) m->__robust = LOST;
	}
	unlock(m);
	return 0;
}
int pthread_mutex_consistent(pthread_mutex_t *m) {
	if (m->__robust != DIED || m->__by != pthread_self()) return EINVAL;
	m->__robust = PTHREAD_MUTEX_ROBUST;
	return 0;
}
int pthread_mutex_init(pthread_mutex_t *restrict m, const pthread_mutexattr_t *restrict a) {
	memset(m, 0, sizeof *m);
	if (a) { m->__type = a->__type; m->__robust = a->__robust; }
	return 0;
}
int pthread_mutex_destroy(pthread_mutex_t *m) { return m->__state ? EBUSY : 0; }
int pthread_mutexattr_init(pthread_mutexattr_t *a) { *a = (pthread_mutexattr_t){ 0 }; return 0; }
int pthread_mutexattr_destroy(pthread_mutexattr_t *a) { return 0; }
int pthread_mutexattr_gettype(const pthread_mutexattr_t *restrict a, int *restrict t) { *t = a->__type; return 0; }
int pthread_mutexattr_settype(pthread_mutexattr_t *a, int t) {
	if (t < PTHREAD_MUTEX_NORMAL || t > PTHREAD_MUTEX_ERRORCHECK) return EINVAL;
	a->__type = t;
	return 0;
}
int pthread_mutexattr_getrobust(const pthread_mutexattr_t *restrict a, int *restrict r) { *r = a->__robust; return 0; }
int pthread_mutexattr_setrobust(pthread_mutexattr_t *a, int r) {
	if (r != PTHREAD_MUTEX_STALLED && r != PTHREAD_MUTEX_ROBUST) return EINVAL;
	a->__robust = r;
	return 0;
}

// Conditions. A signal is a new turn, so who read the old one before it gave the mutex back won't sleep

static int cond(pthread_cond_t *c, pthread_mutex_t *m, long long until) {
	c->__waits++;
	int turn = c->__turn, e = pthread_mutex_unlock(m);
	if (!e) e = point(&c->__turn, turn, until);
	// after this it may be gone
	c->__waits--;
	if (e == EPERM) return e;
	int l = pthread_mutex_lock(m);
	if (e == ECANCELED) pthread_testcancel();
	return l ? l : e == ETIMEDOUT ? e : 0;
}
int pthread_cond_wait(pthread_cond_t *restrict c, pthread_mutex_t *restrict m) { return cond(c, m, 0); }
int pthread_cond_clockwait(pthread_cond_t *restrict c, pthread_mutex_t *restrict m, clockid_t clock, const struct timespec *restrict t) {
	long long at;
	int e = time_of(clock, t, &at);
	return e ? e : cond(c, m, at);
}
int pthread_cond_timedwait(pthread_cond_t *restrict c, pthread_mutex_t *restrict m, const struct timespec *restrict t) { return pthread_cond_clockwait(c, m, c->__clock, t); }
static int wake(pthread_cond_t *c, int n) {
	if (c->__waits) {
		c->__turn++;
		__wax_thread_wake(&c->__turn, n);
	}
	return 0;
}
int pthread_cond_signal(pthread_cond_t *c) { return wake(c, 1); }
int pthread_cond_broadcast(pthread_cond_t *c) { return wake(c, -1); }
int pthread_cond_init(pthread_cond_t *restrict c, const pthread_condattr_t *restrict a) {
	*c = (pthread_cond_t){ .__clock = a ? a->__clock : CLOCK_REALTIME };
	return 0;
}
// It can be called right after a broadcast, so those that were woken may still be on their way out
int pthread_cond_destroy(pthread_cond_t *c) {
	while (c->__waits) __wasi_sched_yield();
	return 0;
}
int pthread_condattr_init(pthread_condattr_t *a) { a->__clock = CLOCK_REALTIME; return 0; }
int pthread_condattr_destroy(pthread_condattr_t *a) { return 0; }
int pthread_condattr_getclock(const pthread_condattr_t *restrict a, clockid_t *restrict c) { *c = a->__clock; return 0; }
int pthread_condattr_setclock(pthread_condattr_t *a, clockid_t c) {
	if (c != CLOCK_REALTIME && c != CLOCK_MONOTONIC) return EINVAL;
	a->__clock = c;
	return 0;
}

// Read-write locks. Readers go before a writer that waits, so one that reads can lock again

static int tryrw(pthread_rwlock_t *l, int write) {
	int s = l->__state;
	while (write ? !s : s >= 0 && s < INT_MAX)
		if (atomic_compare_exchange_weak(&l->__state, &s, write ? -1 : s + 1)) return 0;
	return s == INT_MAX ? EAGAIN : EBUSY;
}
static int rw(pthread_rwlock_t *l, int write, clockid_t c, const struct timespec *t) {
	int e = tryrw(l, write), s;
	long long at = 0;
	if (e != EBUSY) return e;
	if (t && (e = time_of(c, t, &at))) return e;
	l->__waits++;
	while ((e = tryrw(l, write)) == EBUSY)
		if ((s = l->__state) && (write || s < 0) && await(&l->__state, s, at) == ETIMEDOUT) { e = ETIMEDOUT; break; }
	l->__waits--;
	return e;
}
int pthread_rwlock_rdlock(pthread_rwlock_t *l) { return rw(l, 0, 0, NULL); }
int pthread_rwlock_wrlock(pthread_rwlock_t *l) { return rw(l, 1, 0, NULL); }
int pthread_rwlock_tryrdlock(pthread_rwlock_t *l) { return tryrw(l, 0); }
int pthread_rwlock_trywrlock(pthread_rwlock_t *l) { return tryrw(l, 1); }
int pthread_rwlock_timedrdlock(pthread_rwlock_t *restrict l, const struct timespec *restrict t) { return rw(l, 0, CLOCK_REALTIME, t); }
int pthread_rwlock_timedwrlock(pthread_rwlock_t *restrict l, const struct timespec *restrict t) { return rw(l, 1, CLOCK_REALTIME, t); }
int pthread_rwlock_clockrdlock(pthread_rwlock_t *restrict l, clockid_t c, const struct timespec *restrict t) { return rw(l, 0, c, t); }
int pthread_rwlock_clockwrlock(pthread_rwlock_t *restrict l, clockid_t c, const struct timespec *restrict t) { return rw(l, 1, c, t); }
int pthread_rwlock_unlock(pthread_rwlock_t *l) {
	int left = l->__state < 0 ? (l->__state = 0) : --l->__state;
	if (!left && l->__waits) __wax_thread_wake(&l->__state, -1);
	return 0;
}
int pthread_rwlock_init(pthread_rwlock_t *restrict l, const pthread_rwlockattr_t *restrict a) { *l = (pthread_rwlock_t){ 0 }; return 0; }
int pthread_rwlock_destroy(pthread_rwlock_t *l) { return l->__state ? EBUSY : 0; }
int pthread_rwlockattr_init(pthread_rwlockattr_t *a) { *a = (pthread_rwlockattr_t){ 0 }; return 0; }
int pthread_rwlockattr_destroy(pthread_rwlockattr_t *a) { return 0; }

// Barriers

int pthread_barrier_init(pthread_barrier_t *restrict b, const pthread_barrierattr_t *restrict a, unsigned n) {
	if (!n) return EINVAL;
	memset(b, 0, sizeof *b);
	b->__all = n;
	return 0;
}
int pthread_barrier_wait(pthread_barrier_t *b) {
	pthread_mutex_lock(&b->__lock);
	int turn = b->__turn, last = ++b->__here == b->__all;
	if (last) { b->__here = 0; b->__turn++; }
	else b->__waits++;
	pthread_mutex_unlock(&b->__lock);
	if (last) {
		__wax_thread_wake(&b->__turn, -1);
		return PTHREAD_BARRIER_SERIAL_THREAD;
	}
	while (b->__turn == turn) await(&b->__turn, turn, 0);
	b->__waits--;
	return 0;
}
// as with conditions
int pthread_barrier_destroy(pthread_barrier_t *b) {
	while (b->__waits) __wasi_sched_yield();
	return 0;
}
int pthread_barrierattr_init(pthread_barrierattr_t *a) { *a = (pthread_barrierattr_t){ 0 }; return 0; }
int pthread_barrierattr_destroy(pthread_barrierattr_t *a) { return 0; }

// Spin locks

int pthread_spin_init(pthread_spinlock_t *l, int shared) {
	if (shared != PTHREAD_PROCESS_PRIVATE) return EINVAL;
	*l = 0;
	return 0;
}
int pthread_spin_destroy(pthread_spinlock_t *l) { return 0; }
int pthread_spin_trylock(pthread_spinlock_t *l) { return atomic_exchange(l, 1) ? EBUSY : 0; }
int pthread_spin_lock(pthread_spinlock_t *l) {
	// who has it may be waiting for this core
	for (int i = 1; atomic_exchange(l, 1); i++) while (*l) if (++i % 1000 == 0) __wasi_sched_yield();
	return 0;
}
int pthread_spin_unlock(pthread_spinlock_t *l) { *l = 0; return 0; }

// Semaphores

int sem_init(sem_t *s, int shared, unsigned n) {
	if (n > SEM_VALUE_MAX) { errno = EINVAL; return -1; }
	if (shared) { errno = ENOSYS; return -1; }
	*s = (sem_t){ n };
	return 0;
}
int sem_destroy(sem_t *s) { return 0; }
int sem_getvalue(sem_t *restrict s, int *restrict n) { *n = s->__n; return 0; }
int sem_trywait(sem_t *s) {
	int n = s->__n;
	while (n) if (atomic_compare_exchange_weak(&s->__n, &n, n - 1)) return 0;
	errno = EAGAIN;
	return -1;
}
int sem_clockwait(sem_t *restrict s, clockid_t c, const struct timespec *restrict t) {
	long long at = 0;
	int e = 0, was = errno;
	pthread_testcancel();
	if (!sem_trywait(s)) return 0;
	if (t && (e = time_of(c, t, &at))) return __ret(e);
	s->__waits++;
	while (sem_trywait(s)) {
		e = point(&s->__n, 0, at);
		if (e == ETIMEDOUT || e == EINTR || e == ECANCELED) break;
		e = 0;
	}
	s->__waits--;
	errno = was;
	return __ret(e);
}
int sem_timedwait(sem_t *restrict s, const struct timespec *restrict t) { return sem_clockwait(s, CLOCK_REALTIME, t); }
int sem_wait(sem_t *s) { return sem_clockwait(s, 0, NULL); }
// A signal's handler can call this
int sem_post(sem_t *s) {
	int n = s->__n;
	do if (n == SEM_VALUE_MAX) { errno = EOVERFLOW; return -1; }
	while (!atomic_compare_exchange_weak(&s->__n, &n, n + 1));
	if (s->__waits) __wax_thread_wake(&s->__n, 1);
	return 0;
}
