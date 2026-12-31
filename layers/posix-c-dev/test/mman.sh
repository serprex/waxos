# mmap, munmap, mprotect, msync, shm_open & shm_unlink
cat >t.c <<'X'
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s, errno %d\n", __LINE__, #e, errno); bad = 1; } while (0)
#define FAILS(e, n) T((errno = 0, (e)) && errno == (n))
#define P PAGESIZE
#define RW (PROT_READ | PROT_WRITE)
static int ended(void) { int s; wait(&s); return WIFSIGNALED(s) ? WTERMSIG(s) : WEXITSTATUS(s) ? -WEXITSTATUS(s) : 0; }
static int faults(volatile char *p, int writes) {
	if (!fork()) { if (writes) *p = 1; else (void)*p; _exit(0); }
	return ended();
}
static _Atomic int go;
static void *looks(void *a) {
	volatile char *p = a;
	int n = 0;
	while (go < 1) n += *p;
	while (go < 2) ;
	// it's what the last mmap put there
	return (void *)(long)*p;
}
int main(int argc, char **argv) {
	char b[64], *p, *q, *r;
	struct stat s;
	int f, g, i;
	setvbuf(stdout, NULL, _IONBF, 0);
	if (argc > 1) {
		// another program sees what the first one put there
		T((f = shm_open(argv[1], O_RDWR, 0)) >= 0);
		T((p = mmap(NULL, P, RW, MAP_SHARED, f, 0)) != MAP_FAILED && !strcmp(p, "from the parent"));
		strcpy(p, "from the child");
		return bad;
	}

	// anonymous
	T((p = mmap(NULL, 3 * P - 5, RW, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)) != MAP_FAILED && !((long)p % P));
	for (i = 0; i < 3 * P && !p[i]; i++) ;
	T(i == 3 * P);
	memset(p, 7, 3 * P);
	T(!munmap(p + P, P) && p[0] == 7 && p[2 * P] == 7);
	T(faults(p + P, 0) == SIGSEGV && !faults(p, 1));
	T(!munmap(p + P, P));
	// the page is used again, & is 0
	T((q = mmap(NULL, 1, RW, MAP_PRIVATE | MAP_ANON, -1, 0)) != MAP_FAILED && q == p + P && !q[0] && !q[P - 1]);
	T(!munmap(p, 3 * P));
	FAILS(mmap(NULL, 0, RW, MAP_PRIVATE | MAP_ANON, -1, 0) == MAP_FAILED, EINVAL);
	FAILS(mmap(NULL, P, RW, MAP_ANON, -1, 0) == MAP_FAILED, EINVAL);
	FAILS(mmap(NULL, P, RW, MAP_SHARED | MAP_PRIVATE | MAP_ANON, -1, 0) == MAP_FAILED, EINVAL);
	FAILS(mmap(NULL, P, PROT_EXEC, MAP_PRIVATE | MAP_ANON, -1, 0) == MAP_FAILED, ENOTSUP);
	FAILS(mmap(NULL, UINT_MAX, RW, MAP_PRIVATE | MAP_ANON, -1, 0) == MAP_FAILED, ENOMEM);
	FAILS(munmap(p + 1, P) == -1, EINVAL);
	FAILS(munmap(p, 0) == -1, EINVAL);

	// a private copy of a file
	T((f = open("file", O_RDWR | O_CREAT | O_TRUNC, 0644)) >= 0 && write(f, "0123456789", 10) == 10);
	T((p = mmap(NULL, 2 * P, RW, MAP_PRIVATE, f, 0)) != MAP_FAILED && !memcmp(p, "0123456789", 11));
	p[0] = 'x';
	T(pread(f, b, 1, 0) == 1 && *b == '0');
	T(faults(p + P, 0) == SIGSEGV);
	T(!munmap(p, 2 * P));
	FAILS(mmap(NULL, P, PROT_READ, MAP_SHARED, 99, 0) == MAP_FAILED, EBADF);
	FAILS(mmap(NULL, P, PROT_READ, MAP_SHARED, f, 1) == MAP_FAILED, EINVAL);
	T((g = open("/dev/null", O_RDWR)) >= 0);
	FAILS(mmap(NULL, P, PROT_READ, MAP_SHARED, g, 0) == MAP_FAILED, ENODEV);
	close(g);
	T((g = open("file", O_WRONLY)) >= 0);
	FAILS(mmap(NULL, P, PROT_READ, MAP_PRIVATE, g, 0) == MAP_FAILED, EACCES);
	close(g);

	// a shared one: what's written is seen both ways, at once
	T(!futimens(f, (struct timespec[]){ { 5 }, { 5 } }));
	T((p = mmap(NULL, 2 * P, RW, MAP_SHARED, f, 0)) != MAP_FAILED && !memcmp(p, "0123456789", 11));
	T(!fstat(f, &s) && s.st_atime > 5 && s.st_mtime == 5);
	T((q = mmap(NULL, P, PROT_READ, MAP_SHARED, f, 0)) != MAP_FAILED && q != p);
	p[1] = 'y';
	T(q[1] == 'y' && pread(f, b, 3, 0) == 3 && !memcmp(b, "0y2", 3));
	T(pwrite(f, "z", 1, 2) == 1 && p[2] == 'z' && q[2] == 'z');
	T(faults(q, 1) == SIGSEGV && !faults(q, 0) && faults(p + P, 0) == SIGSEGV);
	// what's past the end isn't the file's, & is 0 once it's longer
	p[10] = 'n';
	T(!fstat(f, &s) && s.st_size == 10 && !ftruncate(f, P + 4) && !p[10] && !p[P]);
	p[P + 3] = 'e';
	T(pread(f, b, 9, P + 2) == 2 && !b[0] && b[1] == 'e');
	T(!ftruncate(f, 5) && p[4] == '4' && faults(p + P, 0) == SIGSEGV);
	T(!ftruncate(f, 2 * P) && !p[5] && !p[P + 3]);
	// a child has the same pages
	if (!fork()) { strcpy(p + P, "child"); _exit(0); }
	T(!ended() && !strcmp(p + P, "child"));
	T(!close(f));
	p[0] = 'c';
	T(!msync(p, P, MS_SYNC) && !msync(p, 2 * P, MS_ASYNC | MS_INVALIDATE));
	FAILS(msync(p, P, MS_SYNC | MS_ASYNC) == -1, EINVAL);
	FAILS(msync(p, P, 0) == -1, EINVAL);
	T(!munmap(p, 2 * P) && !munmap(q, P));
	FAILS(msync(p, P, MS_SYNC) == -1, ENOMEM);
	T((f = open("file", O_RDONLY)) >= 0 && read(f, b, 5) == 5 && !memcmp(b, "cyz34", 5) && pread(f, b, 6, P) == 6 && !strcmp(b, "child"));
	FAILS(mmap(NULL, P, RW, MAP_SHARED, f, 0) == MAP_FAILED, EACCES);
	T((p = mmap(NULL, P, PROT_READ, MAP_SHARED, f, P)) != MAP_FAILED && !strcmp(p, "child"));
	FAILS(mprotect(p, P, RW) == -1, EACCES);
	// MAP_FIXED takes the place of what's there
	T(mmap(p, P, RW, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) == p && !*p && (*p = 1));
	T(mmap(p, P, PROT_READ, MAP_SHARED | MAP_FIXED, f, 0) == p && *p == 'c');
	FAILS(mmap(p + 1, P, RW, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) == MAP_FAILED, EINVAL);
	FAILS(mmap(p, -P, PROT_READ, MAP_SHARED | MAP_FIXED, f, 0) == MAP_FAILED, ENOMEM);
	FAILS(mmap(p + 1, -P, PROT_READ, MAP_SHARED | MAP_FIXED, f, 0) == MAP_FAILED, EINVAL);
	T(!munmap(p, P) && !close(f) && !unlink("file"));

	// a call isn't given what the program can't use
	T((p = mmap(NULL, 2 * P, RW, MAP_SHARED | MAP_ANON, -1, 0)) != MAP_FAILED);
	if (!fork()) { *p = 5; _exit(0); }
	T(!ended() && *p == 5);
	T(!mprotect(p + P, P, PROT_NONE) && faults(p + P, 0) == SIGSEGV);
	if (!fork()) { write(1, p + P, 1); _exit(0); }
	T(ended() == SIGSEGV);
	T(!mprotect(p, P, PROT_READ) && *p == 5 && faults(p, 1) == SIGSEGV && !mprotect(p, 2 * P, RW) && !faults(p + P, 1) && p[P] == 1);
	FAILS(mprotect(p, P, PROT_EXEC) == -1, ENOTSUP);
	FAILS(mprotect(p + 1, P, RW) == -1, EINVAL);
	T(!munmap(p, 2 * P));
	FAILS(mprotect(p, P, RW) == -1, ENOMEM);

	// more than the first 2 MiB, & the memory grows after
	T((p = mmap(NULL, 100 * P, RW, MAP_PRIVATE | MAP_ANON, -1, 0)) != MAP_FAILED);
	for (i = 0; i < 100; i++) p[i * P] = i;
	for (i = 1; i < 100; i += 2) T(!mprotect(p + i * P, P, i % 3 ? PROT_READ : PROT_NONE));
	T((q = malloc(200 * P)) != NULL);
	memset(q, 1, 200 * P);
	for (i = 1; i < 100; i += 2) T(!mprotect(p + i * P, P, RW));
	for (i = 0; i < 100 && p[i * P] == i; i++) ;
	T(i == 100);
	for (i = 0; i < 200 * P && q[i] == 1; i++) ;
	T(i == 200 * P && !munmap(p, 100 * P));
	free(q);

	// what's over the edge of two pages that were made apart, in all sizes, by copies & by calls
	T((r = mmap(NULL, 6 * P, RW, MAP_PRIVATE | MAP_ANON, -1, 0)) != MAP_FAILED);
	for (i = 0; i < 6; i += 2) T(mmap(r + i * P, P, RW, MAP_SHARED | MAP_ANON | MAP_FIXED, -1, 0) == r + i * P);
	for (i = 1; i < 8; i++) {
		p = r + P - i;
		long long l = 0x1122334455667788;
		memset(p - 8, 0, 24);
		*(long long *)p = l;
		T(*(long long *)p == l && !memcmp(p, &l, 8) && !p[-1] && !p[8]);
		*(int *)p = 0x01020304;
		T(*(int *)p == 0x01020304 && p[4] == 0x44 && *(short *)(p + 1) == 0x0203);
		*(double *)p = 1.5;
		T(*(double *)p == 1.5);
	}
	// far from what the pointer says
	struct far { char a[3 * P - 3], n[4]; } *w = (void *)r;
	*(int *)w->n = 0x0a0b0c0d;
	T(*(int *)w->n == 0x0a0b0c0d && r[3 * P - 3] == 13 && r[3 * P] == 10);
	for (i = 0; i < 6 * P; i++) r[i] = i % 251;
	memmove(r + 1000, r, 5 * P);
	for (i = 0; i < 5 * P && r[i + 1000] == (char)(i % 251); i++) ;
	T(i == 5 * P);
	memmove(r, r + 1000, 5 * P);
	for (i = 0; i < 5 * P && r[i] == (char)(i % 251); i++) ;
	T(i == 5 * P);
	memset(r + 5, 3, 4 * P);
	T(r[4] == 4 && r[5] == 3 && r[4 * P + 4] == 3 && r[4 * P + 5] == (char)((4 * P + 5) % 251));
	T((q = malloc(6 * P)) != NULL);
	memcpy(q, r, 6 * P);
	T(!memcmp(q, r, 6 * P));
	T((f = open("edge", O_RDWR | O_CREAT | O_TRUNC, 0600)) >= 0 && write(f, r + 7, 5 * P) == 5 * P);
	memset(r, 0, 6 * P);
	T(pread(f, r + 9, 5 * P, 0) == 5 * P && !memcmp(r + 9, q + 7, 5 * P) && !r[8] && !r[5 * P + 9]);
	T(!close(f) && !unlink("edge"));
	free(q);
	// what a child writes to a private page is only its own
	r[P] = 1, r[0] = 1;
	if (!fork()) { T(r[P] == 1); r[P] = 2, r[0] = 2; _exit(r[P] != 2); }
	T(!ended() && r[P] == 1 && r[0] == 2);
	T(!mprotect(r + 2 * P, P, PROT_READ) && !munmap(r + 4 * P, P));
	T(faults(r + 2 * P - 1, 1) == 0);
	if (!fork()) { *(int *)(r + 2 * P - 1) = 0; _exit(0); }
	T(ended() == SIGSEGV);
	if (!fork()) { memset(r, 1, 3 * P); _exit(0); }
	T(ended() == SIGSEGV);
	if (!fork()) { memcpy(r, r + P, 3 * P + 1); _exit(0); }
	T(ended() == SIGSEGV);
	T(!munmap(r, 6 * P));

	// shared memory objects
	shm_unlink("/t.mman");
	FAILS(shm_open("/t.mman", O_RDWR, 0600) == -1, ENOENT);
	T((f = shm_open("/t.mman", O_RDWR | O_CREAT | O_EXCL, 0600)) >= 0 && !fstat(f, &s) && !s.st_size && (s.st_mode & 0777) == 0600);
	T(fcntl(f, F_GETFD) == FD_CLOEXEC);
	FAILS(shm_open("/t.mman", O_RDWR | O_CREAT | O_EXCL, 0600) == -1, EEXIST);
	FAILS(shm_open("/", O_RDWR, 0600) == -1, EINVAL);
	T((p = mmap(NULL, P, RW, MAP_SHARED, f, 0)) != MAP_FAILED && faults(p, 0) == SIGSEGV && !ftruncate(f, P) && !*p);
	strcpy(p, "from the parent");
	if (!fork()) { execl("./t", "t", "/t.mman", NULL); _exit(9); }
	T(!ended() && !strcmp(p, "from the child"));
	T(!shm_unlink("/t.mman") && !strcmp(p, "from the child"));
	FAILS(shm_unlink("/t.mman") == -1, ENOENT);
	T(!munmap(p, P) && !close(f));

	// many at once
	enum { MANY = 64 };
	static char *at[MANY];
	T((f = open("many", O_RDWR | O_CREAT, 0600)) >= 0 && !ftruncate(f, 2 * P));
	for (i = 0; i < MANY; i++) if ((at[i] = mmap(NULL, P, RW, MAP_SHARED, f, i % 2 * P)) == MAP_FAILED) break;
	T(i == MANY);
	*at[0] = 1, *at[1] = 2;
	// a child has them all, & some change in it only
	if (!fork()) {
		for (i = 0; i < MANY && *at[i] == 1 + i % 2; i++) ;
		if (i < MANY || munmap(at[2], P) || mprotect(at[3], P, PROT_READ) || faults(at[2], 0) != SIGSEGV || faults(at[3], 1) != SIGSEGV) _exit(1);
		_exit(faults(at[4], 1));
	}
	T(!ended());
	for (i = 0; i < MANY && *at[i] == 1 + i % 2; i++) ;
	T(i == MANY);
	for (i = 0; i < MANY; i += 2) T(!munmap(at[i], P));
	T(faults(at[MANY - 2], 0) == SIGSEGV && *at[MANY - 1] == 2 && !faults(at[MANY - 1], 1));
	for (i = 1; i < MANY; i += 2) T(!munmap(at[i], P));
	T(!close(f) && !unlink("many"));

	// Threads on other cores see it at once when pages change. This is last, as from here on there's more than one
	pthread_t t[4];
	void *v;
	for (int k = 0; k < 20; k++) {
		go = 0;
		T((p = mmap(NULL, P, RW, MAP_SHARED | MAP_ANON, -1, 0)) != MAP_FAILED);
		for (i = 0; i < 4; i++) T(!pthread_create(&t[i], NULL, looks, p));
		nanosleep(&(struct timespec){ 0, 1000000 }, NULL);
		go = 1;
		nanosleep(&(struct timespec){ 0, 1000000 }, NULL);
		T(mmap(p, P, RW, MAP_SHARED | MAP_ANON | MAP_FIXED, -1, 0) == p);
		*p = 42;
		go = 2;
		for (i = 0; i < 4; i++) T(!pthread_join(t[i], &v) && (long)v == 42);
		T(!munmap(p, P));
	}
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
# memory that grows after a shared page isn't what comes after that page in RAM, wherever in 2 MiB it is
cat >g.c <<'X'
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
enum { P = 65536, FEW = 16, MANY = 20 };
static int grow(int n) { return __asm__(int, "memory.grow", n); }
static char *map(int c) {
	char *p = mmap(NULL, FEW * P, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
	if (p == MAP_FAILED) _exit(9);
	memset(p, c, FEW * P);
	return p;
}
static int all(const char *p, int n, int c) {
	for (int i = 0; i < n * P; i += 64) if (p[i] != c) return 0;
	return 1;
}
int main(void) {
	int st, bad = 0, go[2], done[2];
	char *had[MANY], b;
	// what else is in RAM: before it, & after it by another process
	for (int i = 0; i < MANY; i++) had[i] = map(1);
	for (int i = 0; i < 32; i++) {
		pipe(go), pipe(done);
		if (!fork()) {
			close(go[1]);
			grow(i);
			char *a = map(2);
			write(done[1], "", 1);
			read(go[0], &b, 1);
			char *own = (char *)(grow(31) * P);
			memset(own, 3, 31 * P);
			_exit(!(all(a, FEW, 2) && all(own, 31, 3)));
		}
		read(done[0], &b, 1);
		char *after = map(4);
		write(go[1], "", 1);
		wait(&st);
		bad += st != 0 || !all(after, FEW, 4);
		munmap(after, FEW * P);
		close(go[0]), close(go[1]), close(done[0]), close(done[1]);
	}
	for (int i = 0; i < MANY; i++) bad += !all(had[i], FEW, 1);
	printf("%d bad\n", bad);
	return 0;
}
X
ok 0 '' c17 -o g g.c
ok 0 '0 bad\n' ./g

# once there was an mmap, a bad address is SIGSEGV, & sh has that as the status. So is a stack that's too deep
cat >s.c <<'Y'
#include <sys/mman.h>
static int deep(int n) { volatile char b[70000]; b[n % 100] = b[69999] = n; return deep(n + 1) + b[3]; }
int main(void) {
	mmap(0, 1, PROT_READ, MAP_PRIVATE | MAP_ANON, -1, 0);
	return deep(0) & 0;
}
Y
ok 0 '' c17 -o s s.c
ok 139 '' ./s
