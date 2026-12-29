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
static int nopages;   // there are no page tables on wasm, so no page is shared or protected
#define T(e) do if (!(e)) { printf("line %d: %s, errno %d\n", __LINE__, #e, errno); bad = 1; } while (0)
#define FAILS(e, n) T((errno = 0, (e)) && errno == (n))
#define P PAGESIZE
#define RW (PROT_READ | PROT_WRITE)
static int ended(void) { int s; wait(&s); return WIFSIGNALED(s) ? WTERMSIG(s) : WEXITSTATUS(s) ? -WEXITSTATUS(s) : 0; }
static int faults(volatile char *p, int writes) {
	if (nopages) return SIGSEGV;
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
	nopages = mmap(NULL, P, RW, MAP_SHARED | MAP_ANON, -1, 0) == MAP_FAILED;
	T(!nopages || errno == ENOTSUP);
	T((p = mmap(NULL, 3 * P - 5, RW, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)) != MAP_FAILED && !((long)p % P));
	for (i = 0; i < 3 * P && !p[i]; i++) ;
	T(i == 3 * P);
	memset(p, 7, 3 * P);
	T(!munmap(p + P, P) && p[0] == 7 && p[2 * P] == 7);
	T(faults(p + P, 0) == SIGSEGV && (nopages || !faults(p, 1)));
	T(!munmap(p + P, P));
	// the page is used again, & is 0
	T((q = mmap(NULL, 1, RW, MAP_PRIVATE | MAP_ANON, -1, 0)) != MAP_FAILED && (nopages || q == p + P) && !q[0] && !q[P - 1]);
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

	if (nopages) {
		FAILS(mmap(NULL, P, PROT_READ, MAP_SHARED, f, 0) == MAP_FAILED, ENOTSUP);
		T((p = mmap(NULL, P, RW, MAP_PRIVATE | MAP_ANON, -1, 0)) != MAP_FAILED && !mprotect(p, P, RW) && !msync(p, P, MS_SYNC));
		FAILS(mprotect(p, P, PROT_READ) == -1, ENOTSUP);
		FAILS(mmap(NULL, P, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0) == MAP_FAILED, ENOTSUP);
		puts(bad ? "bad" : "all right");
		return bad;
	}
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
