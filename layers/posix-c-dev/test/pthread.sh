# <pthread.h>, <semaphore.h> & <threads.h>
cat >start.h <<'X'
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <sched.h>
#include <semaphore.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
enum { N = 4 };
static _Atomic int bad;
#define T(e) do if (!(e)) { dprintf(1, "line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static pthread_t all[N];
static void start(void *(*f)(void *)) { for (int i = 0; i < N; i++) T(!pthread_create(&all[i], NULL, f, (void *)i)); }
static void join(void) { for (int i = 0; i < N; i++) T(!pthread_join(all[i], NULL)); }
static struct timespec in(clockid_t c, int ms) {
	struct timespec t;
	clock_gettime(c, &t);
	t.tv_nsec += ms % 1000 * 1000000;
	t.tv_sec += ms / 1000 + t.tv_nsec / 1000000000;
	t.tv_nsec %= 1000000000;
	return t;
}
static long long ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
static void nap(int n) { nanosleep(&(struct timespec){ n / 1000, n % 1000 * 1000000 }, NULL); }
X

# threads, their ends, & their own data
cat >life.c <<'X'
#include "start.h"
static _Thread_local int own = 7;
static pthread_key_t key, again, plain;
static _Atomic int freed, rounds, popped, done;
static void drop(void *v) { freed += (int)v; }
static void more(void *v) { rounds++; pthread_setspecific(again, v); }
static void pop(void *v) { popped = popped * 10 + (int)v; }
static void deep(void) {
	pthread_cleanup_push(pop, (void *)2);
	pthread_exit((void *)42);
	pthread_cleanup_pop(0);
}
static void *leave(void *x) {
	T(own == 7 && !pthread_getspecific(key));
	own = 8;
	T(!pthread_setspecific(key, (void *)5) && !pthread_setspecific(again, (void *)1) && !pthread_setspecific(plain, (void *)1));
	pthread_cleanup_push(pop, (void *)1);
	pthread_cleanup_push(pop, (void *)9);
	pthread_cleanup_pop(0);
	pthread_cleanup_push(pop, (void *)3);
	pthread_cleanup_pop(1);
	deep();
	pthread_cleanup_pop(0);
	return NULL;
}
static void *give(void *x) { return x; }
static void *count(void *x) { done++; return NULL; }
static void *where(void *x) {
	char here;
	T(&here > (char *)x && &here < (char *)x + 32768);
	return pthread_self();
}
static void *late(void *x) { nap(50); return x; }
static _Atomic int go;
static void *joinmain(void *x) {
	void *r;
	T(!pthread_join(*(pthread_t *)x, &r) && r == (void *)3);
	write(1, "joined\n", 7);
	return NULL;
}
static char *pages(void) { return (char *)(__asm__(int, "memory.size") << 16); }
static int down(int n) { volatile char b[4096]; b[0] = 1; return n > 4096 ? down(n - 4096 - 64) & b[0] : b[0]; }
static void *stacked(void *n) { return (void *)down((int)n); }
static void bye(void) { write(1, "bye\n", 4); }
int main(void) {
	pthread_t t;
	void *r;
	pthread_attr_t a;
	size_t n;
	int d;
	T(!pthread_key_create(&key, drop) && !pthread_key_create(&again, more) && !pthread_key_create(&plain, NULL));
	T(!pthread_create(&t, NULL, leave, NULL) && !pthread_join(t, &r) && r == (void *)42);
	T(own == 7 && freed == 5 && rounds == PTHREAD_DESTRUCTOR_ITERATIONS && popped == 321);
	// a key made again starts at NULL
	T(!pthread_setspecific(plain, (void *)1) && !pthread_key_delete(plain) && !pthread_key_create(&plain, NULL) && !pthread_getspecific(plain));
	T(pthread_key_delete(PTHREAD_KEYS_MAX) == EINVAL && pthread_setspecific(PTHREAD_KEYS_MAX, NULL) == EINVAL);
	pthread_key_t k;
	for (d = 3; !pthread_key_create(&k, NULL); d++);
	T(d == PTHREAD_KEYS_MAX);
	T(pthread_join(pthread_self(), NULL) == EDEADLK && pthread_equal(pthread_self(), pthread_self()));

	T(!pthread_attr_init(&a) && !pthread_attr_getdetachstate(&a, &d) && d == PTHREAD_CREATE_JOINABLE);
	T(pthread_attr_setstacksize(&a, PTHREAD_STACK_MIN - 1) == EINVAL && pthread_attr_setdetachstate(&a, 9) == EINVAL);
	// a thread has as much as it says without being asked
	T(!pthread_attr_getstacksize(&a, &n) && n >= 512 << 10 && !pthread_create(&t, NULL, stacked, (void *)(n - 65536)) && !pthread_join(t, &r) && r == (void *)1);
	char *stack = aligned_alloc(16, 32768);
	T(!pthread_attr_setstack(&a, stack, 32768) && !pthread_attr_getstack(&a, &r, &n) && r == stack && n == 32768);
	for (int i = 0; i < 3; i++) T(!pthread_create(&t, &a, where, stack) && !pthread_join(t, &r) && r == t);
	free(stack);
	pthread_attr_init(&a);
	T(!pthread_attr_setstacksize(&a, 1 << 20) && !pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED) && !pthread_attr_destroy(&a));
	// detached before, & after. Their memory is used again
	char *was = pages();
	for (int i = 0; i < 200; i++) {
		T(!pthread_create(&t, &a, count, NULL));
		while (done <= 2 * i) sched_yield();
		T(!pthread_create(&t, NULL, count, NULL) && !pthread_detach(t));
		while (done <= 2 * i + 1) sched_yield();
	}
	T(pages() - was < 64 << 20);
	// many at once, & one after the other
	pthread_t many[100];
	for (int i = 0; i < 100; i++) T(!pthread_create(&many[i], NULL, i % 2 ? late : give, (void *)i));
	for (int i = 0; i < 100; i++) T(!pthread_join(many[i], &r) && (int)r == i);
	for (int i = 0; i < 1000; i++) T(!pthread_create(&t, NULL, give, (void *)i) && !pthread_join(t, &r) && (int)r == i);

	// a copy has one thread, & ends with it
	T(!pthread_create(&t, NULL, late, NULL));
	int p = fork(), s;
	if (!p) { pthread_create(&t, NULL, give, NULL); pthread_join(t, NULL); atexit(bye); pthread_exit(NULL); }
	T(waitpid(p, &s, 0) == p && s == 0 && !pthread_join(t, NULL));
	// the first thread can go too. Then the last one's end is as exit(0)
	static pthread_t first;
	first = pthread_self();
	atexit(bye);
	T(!pthread_create(&t, NULL, joinmain, &first) && !pthread_detach(t));
	if (bad) return 1;
	pthread_exit((void *)3);
}
X
ok 0 '' c17 -o life life.c -l pthread
ok 0 'bye
joined
bye
' ./life

cat >mutex.c <<'X'
#include "start.h"
enum { MANY = 100000 };
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER, r, e, rob;
static pthread_spinlock_t spin;
static sem_t sem;
static int n[5];
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int onces;
static void first(void) { nap(20); onces++; }
static void *add(void *x) {
	pthread_once(&once, first);
	T(onces == 1);
	for (int i = 0; i < MANY; i++) {
		pthread_mutex_lock(&m); n[0]++; pthread_mutex_unlock(&m);
		if (i % 2) pthread_mutex_lock(&r); else while (pthread_mutex_trylock(&r)) sched_yield();
		pthread_mutex_lock(&r); n[1]++; pthread_mutex_unlock(&r); n[1]++; pthread_mutex_unlock(&r);
		pthread_spin_lock(&spin); n[2]++; pthread_spin_unlock(&spin);
		if (i % 4 == 0) { sem_wait(&sem); n[3]++; sem_post(&sem); }
		if (i % 4 == 1) { pthread_mutex_lock(&rob); n[4]++; pthread_mutex_unlock(&rob); }
	}
	return NULL;
}
static void *others(void *x) {
	struct timespec t = in(CLOCK_REALTIME, 30), u = in(CLOCK_MONOTONIC, 60), no = { 0, 1000000000 }, past = { 1 };
	T(pthread_mutex_unlock(&e) == EPERM && pthread_mutex_unlock(&r) == EPERM && pthread_mutex_trylock(&e) == EBUSY && pthread_mutex_trylock(&r) == EBUSY);
	long long a = ms();
	T(pthread_mutex_timedlock(&m, &t) == ETIMEDOUT && ms() - a >= 28);
	T(pthread_mutex_clocklock(&m, CLOCK_MONOTONIC, &u) == ETIMEDOUT && ms() - a >= 58 && ms() - a < 5000);
	T(pthread_mutex_timedlock(&m, &no) == EINVAL && pthread_mutex_timedlock(&m, &past) == ETIMEDOUT && pthread_mutex_clocklock(&m, 9, &t) == EINVAL);
	return NULL;
}
static void *die(void *x) { T(!pthread_mutex_lock(&rob)); if (x) nap(50); return NULL; }
int main(void) {
	pthread_mutexattr_t a;
	pthread_t t;
	int k;
	T(!pthread_mutexattr_init(&a) && !pthread_mutexattr_gettype(&a, &k) && k == PTHREAD_MUTEX_DEFAULT && pthread_mutexattr_settype(&a, 9) == EINVAL && pthread_mutexattr_setrobust(&a, 9) == EINVAL);
	T(!pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE) && !pthread_mutex_init(&r, &a));
	T(!pthread_mutexattr_settype(&a, PTHREAD_MUTEX_ERRORCHECK) && !pthread_mutex_init(&e, &a));
	T(!pthread_mutexattr_setrobust(&a, PTHREAD_MUTEX_ROBUST) && !pthread_mutexattr_getrobust(&a, &k) && k == PTHREAD_MUTEX_ROBUST && !pthread_mutex_init(&rob, &a));
	T(!pthread_spin_init(&spin, PTHREAD_PROCESS_PRIVATE) && !sem_init(&sem, 0, 1));
	start(add);
	join();
	T(n[0] == N * MANY && n[1] == 2 * N * MANY && n[2] == N * MANY && n[3] == N * MANY / 4 && n[4] == N * MANY / 4 && onces == 1);

	T(pthread_mutex_unlock(&e) == EPERM && !pthread_mutex_lock(&e) && pthread_mutex_lock(&e) == EDEADLK && pthread_mutex_trylock(&e) == EBUSY);
	struct timespec no = { 0, -1 };
	T(!pthread_mutex_timedlock(&m, &no) && !pthread_mutex_lock(&r) && !pthread_mutex_trylock(&r) && pthread_mutex_destroy(&m) == EBUSY);
	T(!pthread_create(&t, NULL, others, NULL) && !pthread_join(t, NULL));
	T(!pthread_mutex_unlock(&r) && !pthread_mutex_unlock(&r) && pthread_mutex_unlock(&r) == EPERM && !pthread_mutex_unlock(&e) && !pthread_mutex_unlock(&m) && !pthread_mutex_destroy(&m));

	// whose owner ends
	T(pthread_mutex_consistent(&rob) == EINVAL);
	T(!pthread_create(&t, NULL, die, NULL) && !pthread_join(t, NULL) && pthread_mutex_lock(&rob) == EOWNERDEAD && !pthread_mutex_consistent(&rob) && !pthread_mutex_unlock(&rob));
	T(!pthread_create(&t, NULL, die, (void *)1));
	nap(20);
	// this one waits for it
	T(pthread_mutex_lock(&rob) == EOWNERDEAD && !pthread_mutex_unlock(&rob) && pthread_mutex_lock(&rob) == ENOTRECOVERABLE && pthread_mutex_trylock(&rob) == ENOTRECOVERABLE);
	T(!pthread_join(t, NULL) && !pthread_mutex_destroy(&rob));
	return bad;
}
X
ok 0 '' c17 -o mutex mutex.c
ok 0 '' ./mutex

cat >wait.c <<'X'
#include "start.h"
enum { MANY = 20000, ROUNDS = 3000 };
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t full = PTHREAD_COND_INITIALIZER, empty = PTHREAD_COND_INITIALIZER, c;
static int box[8], have, put, got, turn;
static long long sum;
static void *pass(void *x) {
	int me = (int)x;
	for (;;) {
		pthread_mutex_lock(&m);
		if (me % 2) {
			while (have == 8) pthread_cond_wait(&empty, &m);
			if (put == MANY) { pthread_mutex_unlock(&m); return NULL; }
			box[have++] = ++put;
			pthread_cond_signal(&full);
		} else {
			while (!have && got < MANY) pthread_cond_wait(&full, &m);
			if (got == MANY) { pthread_cond_broadcast(&full); pthread_mutex_unlock(&m); return NULL; }
			sum += box[--have];
			if (++got == MANY) pthread_cond_broadcast(&full);
			// those that put may all wait
			pthread_cond_broadcast(&empty);
		}
		pthread_mutex_unlock(&m);
	}
}
// two that wake each other in turn
static void *pong(void *x) {
	pthread_mutex_lock(&m);
	for (int i = 0; i < ROUNDS; i++) {
		while (turn != (int)x) pthread_cond_wait(&c, &m);
		turn = !turn;
		pthread_cond_signal(&c);
	}
	pthread_mutex_unlock(&m);
	return NULL;
}
static sem_t ping[2];
static void *semping(void *x) {
	for (int i = 0; i < ROUNDS; i++) { T(!sem_wait(&ping[(int)x])); T(!sem_post(&ping[!x])); }
	return NULL;
}
// a cond that's gone as soon as those that wait were woken
static pthread_cond_t *own;
static int ready, inside;
static void *once(void *x) {
	pthread_mutex_lock(&m);
	inside++;
	while (!ready) pthread_cond_wait(own, &m);
	pthread_mutex_unlock(&m);
	return NULL;
}
static pthread_barrier_t *b;
static _Atomic int round_[ROUNDS], serial;
static void *meet(void *x) {
	for (int i = 0; i < ROUNDS; i++) {
		round_[i]++;
		int r = pthread_barrier_wait(b);
		T(r == 0 || r == PTHREAD_BARRIER_SERIAL_THREAD);
		if (r) serial++;
		T(round_[i] == N);
	}
	return NULL;
}
static pthread_barrier_t *last;
static void *leave(void *x) {
	if (pthread_barrier_wait(last)) { pthread_barrier_destroy(last); memset(last, 0, sizeof *last); }
	return NULL;
}
static pthread_rwlock_t rw = PTHREAD_RWLOCK_INITIALIZER;
static int p, q;
static _Atomic int reads;
static void *readwrite(void *x) {
	for (int i = 0; i < MANY; i++) {
		if (i % 10 == 0) {
			T(!pthread_rwlock_wrlock(&rw));
			T(!reads);
			p++; q++;
		} else {
			T(!pthread_rwlock_rdlock(&rw));
			reads++;
			if (i % 100 == 1) sched_yield();
			T(p == q);
			reads--;
		}
		T(!pthread_rwlock_unlock(&rw));
	}
	return NULL;
}
static void *readtogether(void *x) {
	T(!pthread_rwlock_rdlock(&rw));
	pthread_barrier_wait(b);
	T(!pthread_rwlock_unlock(&rw));
	return NULL;
}
static void *rwothers(void *x) {
	struct timespec t = in(CLOCK_REALTIME, 30), u = in(CLOCK_MONOTONIC, 60);
	if (x) T(pthread_rwlock_tryrdlock(&rw) == EBUSY && pthread_rwlock_timedrdlock(&rw, &t) == ETIMEDOUT && pthread_rwlock_clockrdlock(&rw, CLOCK_MONOTONIC, &u) == ETIMEDOUT);
	else T(!pthread_rwlock_tryrdlock(&rw) && !pthread_rwlock_unlock(&rw));
	T(pthread_rwlock_trywrlock(&rw) == EBUSY && pthread_rwlock_timedwrlock(&rw, &t) == ETIMEDOUT && pthread_rwlock_clockwrlock(&rw, CLOCK_MONOTONIC, &u) == ETIMEDOUT);
	return NULL;
}
static sem_t s;
static void came(int n) { sem_post(&s); }
static void nothing(int n) {}
int main(void) {
	start(pass);
	join();
	T(sum == (long long)MANY * (MANY + 1) / 2 && !have);
	pthread_condattr_t a;
	pthread_t t, u;
	clockid_t clock;
	T(!pthread_condattr_init(&a) && !pthread_condattr_getclock(&a, &clock) && clock == CLOCK_REALTIME && pthread_condattr_setclock(&a, 9) == EINVAL);
	T(!pthread_condattr_setclock(&a, CLOCK_MONOTONIC) && !pthread_cond_init(&c, &a));
	T(!pthread_create(&t, NULL, pong, (void *)0) && !pthread_create(&u, NULL, pong, (void *)1) && !pthread_join(t, NULL) && !pthread_join(u, NULL) && !turn);

	struct timespec w = in(CLOCK_MONOTONIC, 30), no = { 0, 1000000000 };
	long long from = ms();
	int e;
	pthread_mutex_lock(&m);
	while (!(e = pthread_cond_timedwait(&c, &m, &w)));
	T(e == ETIMEDOUT && ms() - from >= 28 && ms() - from < 5000 && pthread_mutex_trylock(&m) == EBUSY);
	w = in(CLOCK_REALTIME, 30);
	from = ms();
	while (!(e = pthread_cond_timedwait(&full, &m, &w)));
	T(e == ETIMEDOUT && ms() - from >= 28 && ms() - from < 5000);
	w = in(CLOCK_REALTIME, 10);
	while (!(e = pthread_cond_clockwait(&c, &m, CLOCK_REALTIME, &w)));
	T(e == ETIMEDOUT && pthread_cond_timedwait(&c, &m, &no) == EINVAL);
	pthread_mutex_unlock(&m);
	T(!pthread_cond_destroy(&c));
	for (int i = 0; i < 200; i++) {
		own = malloc(sizeof *own);
		pthread_cond_init(own, NULL);
		ready = inside = 0;
		start(once);
		for (int k = 0; k < N; ) { pthread_mutex_lock(&m); k = inside; pthread_mutex_unlock(&m); }
		pthread_mutex_lock(&m);
		ready = 1;
		pthread_cond_broadcast(own);
		pthread_mutex_unlock(&m);
		pthread_cond_destroy(own);
		memset(own, 0x55, sizeof *own);
		join();
		for (int k = 0; k < sizeof *own; k++) T(((char *)own)[k] == 0x55);
		free(own);
	}

	sem_init(&ping[0], 0, 1);
	sem_init(&ping[1], 0, 0);
	T(!pthread_create(&t, NULL, semping, (void *)0) && !pthread_create(&u, NULL, semping, (void *)1) && !pthread_join(t, NULL) && !pthread_join(u, NULL));

	b = malloc(sizeof *b);
	T(pthread_barrier_init(b, NULL, 0) == EINVAL && !pthread_barrier_init(b, NULL, N));
	start(meet);
	join();
	T(serial == ROUNDS && !pthread_barrier_destroy(b));
	for (int i = 0; i < 200; i++) { last = b; pthread_barrier_init(b, NULL, N); start(leave); join(); }

	start(readwrite);
	join();
	T(p == N * MANY / 10 && p == q);
	pthread_barrier_init(b, NULL, N);
	start(readtogether);
	join();
	T(!pthread_rwlock_rdlock(&rw) && !pthread_rwlock_rdlock(&rw) && !pthread_create(&t, NULL, rwothers, (void *)0) && !pthread_join(t, NULL) && !pthread_rwlock_unlock(&rw) && pthread_rwlock_destroy(&rw) == EBUSY && !pthread_rwlock_unlock(&rw));
	T(!pthread_rwlock_wrlock(&rw) && !pthread_create(&t, NULL, rwothers, (void *)1) && !pthread_join(t, NULL) && !pthread_rwlock_unlock(&rw) && !pthread_rwlock_destroy(&rw));

	int v;
	w = in(CLOCK_REALTIME, 30);
	from = ms();
	T(!sem_init(&s, 0, 2) && !sem_wait(&s) && !sem_trywait(&s) && sem_trywait(&s) == -1 && errno == EAGAIN && !sem_getvalue(&s, &v) && v == 0);
	T(sem_timedwait(&s, &w) == -1 && errno == ETIMEDOUT && ms() - from >= 28 && sem_timedwait(&s, &no) == -1 && errno == EINVAL);
	T(sem_init(&s, 0, SEM_VALUE_MAX + 1u) == -1 && errno == EINVAL && !sem_init(&s, 0, SEM_VALUE_MAX) && sem_post(&s) == -1 && errno == EOVERFLOW);
	// a handler can end a wait
	sem_init(&s, 0, 0);
	signal(SIGALRM, came);
	alarm(1);
	T(!sem_wait(&s));
	sigaction(SIGALRM, &(struct sigaction){ .sa_handler = nothing }, NULL);
	alarm(1);
	T(sem_wait(&s) == -1 && errno == EINTR && !sem_destroy(&s));
	return bad;
}
X
ok 0 '' c17 -o wait wait.c
ok 0 '' ./wait

cat >c.c <<'X'
#include <stdio.h>
#include <threads.h>
#ifdef __STDC_NO_THREADS__
#error
#endif
static mtx_t m, r;
static cnd_t c;
static tss_t k;
static once_flag o = ONCE_FLAG_INIT;
static thread_local int own = 1;
static int n, bad, freed, onces;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static void once(void) { onces++; }
static void drop(void *x) { mtx_lock(&m); freed += *(int *)x; mtx_unlock(&m); }
static int f(void *x) {
	static int v = 3; // drop reads it after this ends
	call_once(&o, once);
	own += *(int *)x;
	tss_set(k, &v);
	for (int i = 0; i < 10000; i++) { mtx_lock(&m); n++; mtx_unlock(&m); }
	T(mtx_trylock(&r) == thrd_busy);
	mtx_lock(&m);
	cnd_signal(&c);
	mtx_unlock(&m);
	if (own == 2) thrd_exit(-5);
	return own;
}
int main(void) {
	thrd_t t[3];
	int x[3] = { 0, 1, 2 }, v;
	struct timespec at;
	T(mtx_init(&m, mtx_plain) == thrd_success && mtx_init(&r, mtx_timed | mtx_recursive) == thrd_success && cnd_init(&c) == thrd_success && tss_create(&k, drop) == thrd_success);
	T(mtx_lock(&r) == thrd_success && mtx_trylock(&r) == thrd_success);
	mtx_lock(&m);
	for (int i = 0; i < 3; i++) T(thrd_create(&t[i], f, &x[i]) == thrd_success);
	while (n < 30000) T(cnd_wait(&c, &m) == thrd_success);
	mtx_unlock(&m);
	for (int i = 0; i < 3; i++) T(thrd_join(t[i], &v) == thrd_success && v == (i == 1 ? -5 : i + 1));
	T(n == 30000 && own == 1 && freed == 9 && onces == 1 && thrd_equal(thrd_current(), thrd_current()));
	timespec_get(&at, TIME_UTC);
	mtx_lock(&m);
	while ((v = cnd_timedwait(&c, &m, &at)) == thrd_success);
	T(v == thrd_timedout && !thrd_sleep(&(struct timespec){ 0, 1000 }, NULL));
	return bad;
}
X
ok 0 '' c17 -o c c.c
ok 0 '' ./c
