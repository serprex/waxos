# c17's _Atomic & _Thread_local, <stdatomic.h>, & programs with threads

# each op on something atomic does what it does on the same type without it
cat >ops.c <<'X'
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
#define SAME(a, b) (!memcmp(&(a), &(b), sizeof (a)))
#define OP(X, op, x, y) do { \
	X p = x, r, q; \
	struct { char c; _Atomic X a; } s; \
	_Atomic X l; \
	atomic_init(&s.a, x); l = x; \
	r = (p op y); q = (s.a op y); T(SAME(r, q)); q = s.a; T(SAME(p, q)); \
	q = (l op y); T(SAME(r, q)); q = l; T(SAME(p, q)); \
	s.a op y; p op y; q = s.a; T(SAME(p, q)); \
} while (0)
#define STEP(X, x) do { \
	X p = x, r, q; _Atomic X a = x, *at = &a; \
	r = p++; q = (*at)++; T(SAME(r, q)); r = ++p; q = ++*at; T(SAME(r, q)); \
	r = p--; q = (*at)--; T(SAME(r, q)); r = --p; q = --*at; T(SAME(r, q)); \
	(*at)++; p++; q = a; T(SAME(p, q)); \
} while (0)
#define FLOAT(X, x, y) do { STEP(X, x); OP(X, =, x, y); OP(X, +=, x, y); OP(X, -=, x, y); OP(X, *=, x, y); OP(X, /=, x, y); } while (0)
#define INT(X, x, y) do { FLOAT(X, x, y); OP(X, %=, x, y); OP(X, &=, x, y); OP(X, |=, x, y); OP(X, ^=, x, y); OP(X, <<=, x, 3); OP(X, >>=, x, 3); } while (0)
#define ALL(X) do { INT(X, 100, 7); INT(X, -1, 3); INT(X, 0x7fffffff, 0x80); INT(X, 0x8081, -2); INT(X, 0x123456789abcdefll, 0x1000000001ll); \
	OP(X, +=, 5, 2.75); OP(X, *=, 5, 1.5f); } while (0)
#define FETCH(X, x, y) do { \
	_Atomic X a = x; X e = x, w; \
	T(atomic_fetch_add(&a, y) == e); e += y; T(atomic_load(&a) == e); \
	T(atomic_fetch_sub(&a, 1) == e); e -= 1; T(atomic_fetch_or_explicit(&a, y, memory_order_relaxed) == e); e |= y; \
	T(atomic_fetch_xor(&a, x) == e); e ^= x; T(atomic_fetch_and(&a, y) == e); e &= y; \
	T(atomic_exchange(&a, x) == e); e = x; w = e + 1; \
	T(!atomic_compare_exchange_strong(&a, &w, y)); T(w == e && a == e); \
	T(atomic_compare_exchange_weak(&a, &w, y)); T(w == e && a == (X)(y)); \
	atomic_store_explicit(&a, x, memory_order_release); T(atomic_load_explicit(&a, memory_order_acquire) == e); \
} while (0)

typedef struct { int a, b; char c[9]; } S;
typedef union { short s; char c; } U;
static _Atomic S s = { 1, 2, "abc" };
static _Atomic(U) u;
static _Atomic int many[3] = { 1, 2, 3 };
static _Atomic double *_Atomic place;
static int calls;
static int count(void) { return ++calls; }
static S give(void) { return s; }
static int take(S x) { return x.a * 10 + x.b; }
static int kind(_Atomic short x) { _Atomic short *p = &x; return ++*p; }

// a func each, as together they would be too large for k1 in node
static void all1(void) { ALL(char); }
static void all2(void) { ALL(signed char); }
static void all3(void) { ALL(unsigned char); }
static void all4(void) { ALL(short); }
static void all5(void) { ALL(unsigned short); }
static void all6(void) { ALL(int); }
static void all7(void) { ALL(unsigned); }
static void all8(void) { ALL(long); }
static void all9(void) { ALL(unsigned long); }
static void all10(void) { ALL(long long); }
static void all11(void) { ALL(unsigned long long); }
int main(void) {
	all1(); all2(); all3(); all4(); all5(); all6(); all7(); all8(); all9(); all10(); all11();
	FLOAT(float, 1.1f, 3.3f); FLOAT(double, 1.1, 3.3); FLOAT(long double, -1e300, 1e10); OP(float, -=, 1e10f, 7); OP(double, =, 0.0 / 0.0, -0.0);
	OP(_Bool, =, 0, 5); OP(_Bool, +=, 1, 5); OP(_Bool, -=, 1, 1); OP(_Bool, ^=, 1, 1); OP(_Bool, |=, 0, 256); OP(_Bool, &=, 1, 2);
	FETCH(signed char, -7, 100); FETCH(unsigned char, 250, 100); FETCH(short, -7, 30000); FETCH(unsigned short, 65535, 9);
	FETCH(int, -7, 0x7fffffff); FETCH(unsigned, 7, 0xffffffff); FETCH(long long, -7, 0x7fffffffffffffffll); FETCH(unsigned long long, 7, ~0ull);

	double d[4] = { 1, 2, 3, 4 }, was = 3;
	_Atomic double *p = (_Atomic double *)d;
	place = p;
	T(*place++ == 1 && *++place == 3 && place - p == 2);
	T((place -= 1) == p + 1 && atomic_fetch_add(&place, 2) == p + 1 && *place == 4);
	T(atomic_exchange(p + 2, 9) == 3 && !atomic_compare_exchange_strong(p + 2, &was, 1) && was == 9 && atomic_compare_exchange_strong(p + 2, &was, 0.5) && d[2] == 0.5);
	// what's on both sides happens once
	many[count()] += count();
	T(calls == 2 && many[1] == 4 && many[0] == 1 && many[2] == 3);
	T(atomic_exchange(&many[count() - 1], count()) == 3 && calls == 4 && many[2] == 4);
	T(kind(32767) == -32768);

	S x = s, y = { 5, 6, "z" }, z;
	T(x.a == 1 && x.b == 2 && !strcmp(x.c, "abc") && take(s) == 12);
	z = s = y;
	T(z.b == 6 && take(give()) == 56);
	z = atomic_exchange(&s, x);
	T(take(z) == 56 && take(atomic_load(&s)) == 12);
	T(!atomic_compare_exchange_strong(&s, &y, z) && take(y) == 12);
	T(atomic_compare_exchange_strong(&s, &y, z) && take(s) == 56);
	atomic_store(&s, ((S){ 7, 8 }));
	T(take(s) == 78 && take(calls ? s : y) == 78);
	U v = { .s = 300 };
	u = v;
	T((v = u).s == 300);
	_Atomic S own = { 3, 4 };
	S copy = own;
	T(take(copy) == 34);
	T(sizeof(_Atomic S) == sizeof(S) && _Generic(many[0], int: 1, default: 0) && _Generic(&many[0], int *: 0, _Atomic int *: 1));
	T(atomic_is_lock_free(p) && !atomic_is_lock_free(&s) && ATOMIC_LLONG_LOCK_FREE == 2);

	atomic_flag f = ATOMIC_FLAG_INIT;
	T(!atomic_flag_test_and_set(&f) && atomic_flag_test_and_set_explicit(&f, memory_order_acquire));
	atomic_flag_clear(&f);
	T(!atomic_flag_test_and_set(&f));
	atomic_thread_fence(memory_order_seq_cst);
	__asm__(void, "atomic.fence");
	return bad;
}
X
ok 0 '' c17 -o ops ops.c
ok 0 '' ./ops

# programs look for the macro
printf '#include <errno.h>\n#ifndef errno\n#error\n#endif\nint main(void) { return errno; }\n' >mac.c
ok 0 '' c17 -o mac mac.c
ok 0 '' ./mac

# not C, each with what's wrong
no() {
	printf '%s\n' "$1" >no.c
	bad 1 '' c17 -c no.c
}
no '_Atomic struct { int a; } s; int f(void) { return s.a; }'
no 'struct { _Atomic int a : 3; } s;'
no 'typedef int A[2]; _Atomic A a;'
no '_Atomic(const int) a;'
no '_Atomic(int[2]) a;'
no 'int a; int f(void) { return __builtin_atomic_add(&a, 1); }'
no '_Atomic float a; float f(void) { return __builtin_atomic_add(&a, 1); }'
no 'const _Atomic int a; int f(void) { return __builtin_atomic_swap(&a, 1); }'
no '_Thread_local int f(void);'
no 'void f(void) { _Thread_local int a; }'
no 'void f(_Thread_local int a) { }'
no 'typedef _Thread_local int a;'
no 'struct { _Thread_local int a; } s;'
no '_Thread_local int a; int *p = &a;'
no 'extern int a; _Thread_local int a;'

# thread-local data, from another file & from a library too
cat >own.c <<'X'
#include <errno.h>
static int plain = 5;
_Thread_local int *to = &plain;
_Thread_local char zeros[1000];
static _Thread_local short here = 7;
int next(void) { static _Thread_local int n = 40; errno = n; return n++ + here++; }
int isplain(void) { return *to == 5 && to == &plain; }
X
cat >threads.c <<'X'
#include <errno.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
_Import("waxos", "thread_exit") int thread_exit(_Atomic int *);
_Import("waxos", "thread_wait32") int thread_wait32(_Atomic int *, int, long long);
int __thread_new(void (*)(void *), void *, void *, void *, void *, int *);
extern char __tls_image[], __tls_filled[], __tls_size[], __tls_align[];
enum { N = 4, TIMES = 5000 };

extern _Thread_local int *to;
extern _Thread_local char zeros[1000];
int next(void), isplain(void);
_Alignas(64) _Thread_local char text[70] = "text";
static _Atomic int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)

typedef struct { int a, b, c; } S;
static _Atomic int count, live[N];
static _Atomic signed char small;
static _Atomic unsigned short middle;
static _Atomic long long large;
static _Atomic float real;
static _Atomic double third;
static _Atomic _Bool odd;
static _Atomic unsigned times3 = 1;
static _Atomic S all;
static atomic_flag lock = ATOMIC_FLAG_INIT;
static int locked;
static _Atomic(char *) end;

static void fresh(void) {
	T(!errno && isplain() && !strcmp(text, "text") && (uintptr_t)text % 64 == 0);
	for (int i = 0; i < 1000; i++) T(!zeros[i]);
}
static void run(void *x) {
	int me = (int)x;
	fresh();
	for (int i = 0; i < 100; i++) {
		T(next() == 47 + 2 * i && errno == 40 + i);
		zeros[i * 10] = text[i % 60 + 5] = me + 1;
	}
	to = &me;
	for (int i = 0; i < TIMES; i++) {
		count++;
		small += 3;
		--middle;
		large += 0x100000001ll;
		real += 1;
		third -= 0.5;
		odd ^= 1;
		times3 *= 3;
		S was = all, now;
		do now = (S){ was.a + 1, was.b + 2, was.a + was.b + was.c }; while (!atomic_compare_exchange_weak(&all, &was, now));
		while (atomic_flag_test_and_set(&lock)) ;
		locked++;
		atomic_flag_clear(&lock);
		end++;
	}
	T(*to == me && errno == 139 && zeros[990] == me + 1 && text[5] == me + 1);
	thread_exit(&live[me]);
}
int main(void) {
	int filled = (int)__tls_filled, size = (int)__tls_size, align = (int)__tls_align;
	if (align < 64 || filled >= size || size < 1070) return 1;
	fresh();
	next();
	text[0] = 'n';
	for (int i = 0; i < N; i++) {
		char *stack = aligned_alloc(16, 16384), *own = aligned_alloc(align, (size + align - 1) / align * align);
		int id;
		memset(memcpy(own, __tls_image, filled) + filled, 0, size - filled);
		live[i] = 1;
		if (__thread_new(run, (void *)i, stack + 16384, stack, own, &id)) return 2;
	}
	for (int i = 0; i < N; i++) while (live[i]) thread_wait32(&live[i], 1, 0);
	T(errno == 40 && next() == 49 && !strcmp(text, "next") && !zeros[990] && isplain());
	enum { M = N * TIMES };
	unsigned p = 1;
	for (int i = 0; i < M; i++) p *= 3;
	T(count == M && small == (signed char)(M * 3) && middle == (unsigned short)-M && large == M * 0x100000001ll);
	T(real == M && third == -M / 2 && !odd && times3 == p && locked == M && end == (char *)M);
	S a = all;
	int c = 0;
	for (int i = 0; i < M; i++) c += 3 * i;
	T(a.a == M && a.b == 2 * M && a.c == c);
	return bad;
}
X
ok 0 '' c17 -c own.c
ok 0 '' ar -rc libown.a own.o
ok 0 '' c17 -o threads threads.c -L . -l own
ok 0 '' ./threads
ok 0 '' strip threads
ok 0 '' ./threads

# with one thread it's data like any other
cat >one.c <<'X'
#include <errno.h>
extern _Thread_local int *to;
int next(void), isplain(void);
_Thread_local int zero;
int main(void) { return !(next() == 47 && next() == 49 && errno == 41 && isplain() && !zero++); }
X
ok 0 '' c17 -o one one.c own.o
ok 0 '' ./one
echo 'extern int here2; int *p = &here2; int main(void) { return *p; }' >addr.c
echo '_Thread_local int here2;' >addr2.c
bad 1 '' c17 -o addr addr.c addr2.c
ok 0 'errno U 0 0\nisplain T 1 1b\nnext T 0 36\nto D 0 4\nzeros B c 3e8\n' nm -P own.o
