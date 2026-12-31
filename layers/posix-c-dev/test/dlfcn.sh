# dlopen: a .o in a running program, with each side using what the other has
cat >lib.c <<'X'
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int count = 5, zero[100];
static const char *words[] = { "one", "two" };
extern int inmain;
int *where = &inmain;
int usemain(int);
static int cmp(const void *a, const void *b) { return *(int *)a - *(int *)b; }
int (*const table[])(const void *, const void *) = { cmp };
void (*freer)(void *) = free;
int add(int a, int b) { return a + b + count++; }
const char *word(int i) { return words[i]; }
int sorted(void) { int a[] = { 3, 1, 2 }; qsort(a, 3, sizeof *a, table[0]); return a[0] * 100 + a[1] * 10 + a[2]; }
double fancy(double x, long long y, char *out, size_t n) { snprintf(out, n, "%g %lld %d", x, y, usemain(4)); return x * y; }
int seterr(void) { errno = 7; return *where + zero[99]; }
int *errat(void) { return &errno; }
struct big { int a[9]; };
struct big give(struct big b) { b.a[8]++; return b; }
X
cat >more.c <<'X'
int add(int, int);
extern int count;
int twice(int x) { return 2 * x + count; }
int (*same(void))(int, int) { return add; }
X
echo '_Thread_local int own; int *o(void) { return &own; }' >own.c
echo 'int missing(void); int m(void) { return missing(); }' >miss.c
cat >t.c <<'X'
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
int inmain = 11;
int usemain(int x) { return x * inmain; }
struct big { int a[9]; };
static int bad;
#define T(e) do if (!(e)) printf("line %d: %s\n", __LINE__, #e), bad = 1; while (0)
static int said(void) {
	char *s = dlerror();
	return s && *s && !strchr(s, 10) && !dlerror();
}
static int *(*errat)(void);
static int (*seterr)(void);
static void *thread(void *x) { errno = 1; T(errat() == &errno && seterr() == 11 && errno == 7); return x; }
int main(int argc, char **argv) {
	void *h = dlopen("./lib.o", RTLD_NOW | RTLD_GLOBAL); T(h); void *g = dlopen("./more.o", RTLD_LAZY), *p = dlopen(NULL, RTLD_LAZY);
	T(h); T(g); T(p);
	if (!h || !g) return 1;
	int (*add)(int, int) = (int (*)(int, int))dlsym(h, "add");
	T(add && add(1, 2) == 8 && add(1, 2) == 9 && *(int *)dlsym(h, "count") == 7);
	T(!strcmp(((char *(*)(int))dlsym(h, "word"))(1), "two") && ((int (*)(void))dlsym(h, "sorted"))() == 123);
	char b[99];
	T(((double (*)(double, long long, char *, size_t))dlsym(h, "fancy"))(1.5, 4, b, sizeof b) == 6 && !strcmp(b, "1.5 4 44"));
	seterr = (int (*)(void))dlsym(h, "seterr");
	errat = (int *(*)(void))dlsym(h, "errat");
	T(seterr() == 11 && errno == 7 && errat() == &errno);
	struct big x = { .a = { [8] = 4 } };
	T(((struct big (*)(struct big))dlsym(h, "give"))(x).a[8] == 5);
	T(((int (*)(int))dlsym(g, "twice"))(4) == 15);
	T(((int (*(*)(void))(int, int))dlsym(g, "same"))() == add);
	T(*(void (**)(void *))dlsym(h, "freer") == free && dlsym(p, "free") == (void *)free && dlsym(p, "inmain") == &inmain && dlsym(p, "errno") == &errno && dlsym(p, "add") == (void *)add);
	T(dlopen("lib.o", RTLD_NOW) == NULL); T(said());
	T(dlopen(".//lib.o", RTLD_NOW) == h && !dlclose(h) && !dlclose(h));
	Dl_info_t i;
	T(dladdr((void *)add, &i) && !strcmp(i.dli_fname, "./lib.o") && !strcmp(i.dli_sname, "add") && i.dli_saddr == (void *)add);
	T(dladdr(&inmain, &i) && !strcmp(i.dli_sname, "inmain") && !strcmp(i.dli_fname, "./t"));
	T(dladdr((char *)dlsym(h, "zero") + 8, &i) && !strcmp(i.dli_sname, "zero"));
	T(dladdr((void *)main, &i) && !strcmp(i.dli_sname, "main"));
	T(!dlopen("./own.o", RTLD_NOW) && said() && !dlopen("./miss.o", RTLD_NOW) && strstr(dlerror(), "missing"));
	T(!dlsym(h, "sort") && said() && !dlsym(NULL, "add") && said() && dlclose(NULL) && said() && !dladdr(b, &i) && said());
	int st;
	T(!dlerror() && (fork() || (_exit(add(1, 1) - *(int *)dlsym(h, "count")), 0)) && wait(&st) > 0 && st == 1 << 8);
	pthread_t t;
	T(!pthread_create(&t, NULL, thread, NULL) && !pthread_join(t, NULL));
	T(!dlopen("./t.c", RTLD_NOW)); T(said());
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -c lib.c more.c own.c miss.c
ok 0 '' c17 -o t t.c -l dl
ok 0 'all right\n' ./t

# files with no address of a function, or nothing at all, & files that want other types than the program has
echo 'int f(int x) { return x + 1; }' >plain.c
echo 'int n = 5, *p = &n;' >data.c
echo 'static int n;' >none.c
cat >wrong.c <<'X'
void hop(int, int);
int ok(int);
int three(void) { return ok(2); }
void bad(void) { hop(1, 2); }
X
cat >points.c <<'X'
int hop();
int (*at(void))(int) { return hop; }
X
cat >w.c <<'X'
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
int hop(int x) { return x * 2; }
int ok(int x) { return x + 1; }
static int bad;
#define T(e) do if (!(e)) printf("line %d: %s\n", __LINE__, #e), bad = 1; while (0)
int main(void) {
	void *h = dlopen("./plain.o", RTLD_NOW);
	T(h && ((int (*)(int))dlsym(h, "f"))(1) == 2);
	T((h = dlopen("./data.o", RTLD_NOW)) && **(int **)dlsym(h, "p") == 5 && *(int **)dlsym(h, "p") == dlsym(h, "n"));
	T((h = dlopen("./none.o", RTLD_NOW)) && !dlsym(h, "n") && dlerror());
	for (int i = 0; i < 3; i++) T(!dlopen("./wrong.o", RTLD_NOW) && strstr(dlerror(), "hop has other types"));
	// one that is never called does no harm
	T((h = dlopen("./wrong.o", RTLD_LAZY)) && ((int (*)(void))dlsym(h, "three"))() == 3);
	T((h = dlopen("./points.o", RTLD_NOW)) && ((int (*(*)(void))(int))dlsym(h, "at"))() == hop);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -c plain.c data.c none.c wrong.c points.c
ok 0 '' c17 -o w w.c
ok 0 'all right\n' ./w

# a name the program has too stays the program's
cat >u.c <<'X'
#include <dlfcn.h>
#include <stdio.h>
int getopt(int x) { return x + 1; }
int main(void) { return !dlopen(NULL, RTLD_LAZY) || ((int (*)(int))dlsym(dlopen(NULL, RTLD_LAZY), "getopt"))(1) != 2; }
X
ok 0 '' c17 -o u u.c
ok 0 '' ./u

# files that are damaged only fail
cat >bad.c <<'X'
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int inmain;
int usemain(int x) { return x; }
int main(void) {
	static unsigned char b[20000];
	FILE *f = fopen("lib.o", "rb");
	int n = fread(b, 1, sizeof b, f), said = 0;
	fclose(f);
	for (int i = 0; i < 240; i++) {
		char name[20];
		int at = i * 7919 % n, was = b[at], len = i % 3 ? n : at;
		if (i % 3) b[at] ^= 1 << i % 8;
		snprintf(name, sizeof name, "./b%d.o", i);
		f = fopen(name, "wb");
		fwrite(b, 1, len, f);
		fclose(f);
		if (!dlopen(name, RTLD_NOW)) said += dlerror() != NULL;
		else said++;
		remove(name);
		b[at] = was;
	}
	printf("%d\n", said);
	return 0;
}
X
ok 0 '' c17 -o bad bad.c
ok 0 '240\n' ./bad

# threads that run already can use what another one loads or makes
cat >late.c <<'X'
#include <errno.h>
#include <stdlib.h>
int hits = 5;
static int by(int n) { return hits += n; }
int (*const how)(int) = by;
int hit(int n) { return how(n); }
int *errat(void) { errno = 7; return &errno; }
void *(*alloc(void))(size_t) { return malloc; }
X
cat >p.c <<'X'
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>
#include <wasm.h>
static int bad;
#define T(e) do if (!(e)) printf("line %d: %s\n", __LINE__, #e), bad = 1; while (0)
static int (*_Atomic hit)(int), (*_Atomic made)(void);
static int *(*errat)(void);
static void *(*(*alloc)(void))(size_t);
static atomic_int up;
static sem_t go;
static void uses(void) {
	errno = 1;
	T(hit(0) == 6 && errat() == &errno && errno == 7 && alloc() == malloc);
}
// never asks for anything, so it has to be interrupted
static void *spins(void *x) {
	up++;
	while (!hit);
	uses();
	up++;
	while (!made);
	T(made() == 42);
	return x;
}
static void *sleeps(void *x) {
	up++;
	sem_wait(&go);
	uses();
	return x;
}
static void *loads(void *x) {
	void *h = dlopen("./late.o", RTLD_NOW);
	if (!h) { puts(dlerror()); exit(1); }
	errat = (int *(*)(void))dlsym(h, "errat");
	alloc = (void *(*(*)(void))(size_t))dlsym(h, "alloc");
	int (*f)(int) = (int (*)(int))dlsym(h, "hit");
	T(f(1) == 6);
	hit = f;
	return x;
}
static void *late(void *x) { uses(); return x; }
// all make functions at the same time, & call those of the others
enum { THREADS = 6, EACH = 20 };
static int (*_Atomic fs[THREADS * EACH])(void);
static int (*make(int n))(void) {
	wasm_buf b = {0};
	wasm_uint(&b, 0);
	wasm_op(&b, 0x41); wasm_int(&b, n); wasm_op(&b, 0x0b);
	int (*f)(void) = (int (*)(void))wasm_func(">i", &b);
	wasm_free(&b);
	return f;
}
static void *makes(void *x) {
	int me = (int)x;
	for (int i = 0; i < EACH; i++) {
		int (*f)(void) = make(1000 + me * EACH + i);
		if (!f) { T(!"make"); exit(1); }
		fs[me * EACH + i] = f;
	}
	for (int i = 0; i < THREADS * EACH; i++) {
		while (!fs[i]) sched_yield();
		if (fs[i]() != 1000 + i) { T(!"fs"); break; }
	}
	return x;
}
int main(void) {
	pthread_t t[THREADS], u;
	sem_init(&go, 0, 0);
	pthread_create(t, NULL, spins, NULL);
	pthread_create(t + 1, NULL, spins, NULL);
	pthread_create(t + 2, NULL, sleeps, NULL);
	while (up < 3) sched_yield();
	pthread_create(&u, NULL, loads, NULL);
	pthread_join(u, NULL);
	uses();
	sem_post(&go);
	pthread_create(&u, NULL, late, NULL);
	pthread_join(u, NULL);
	while (up < 5) sched_yield();
	made = make(42);
	T(made && made() == 42);
	int st;
	T(fork() || (_exit(made() == 42 && hit(0) == 6 && make(43)() == 43 ? 3 : 4), 0));
	T(wait(&st) > 0 && st == 3 << 8);
	for (int i = 0; i < 3; i++) pthread_join(t[i], NULL);
	for (int i = 0; i < THREADS; i++) pthread_create(t + i, NULL, makes, (void *)i);
	for (int i = 0; i < THREADS; i++) pthread_join(t[i], NULL);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -c late.c
ok 0 '' c17 -o p p.c
ok 0 'all right\n' ./p
