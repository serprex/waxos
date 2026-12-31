// What bench.sh runs: how long os takes for what programs ask it. Each line is a name, a number & its unit, of the best of 3 rounds
//   bench            the calls
//   bench start CMD  how long CMD takes the first time, when it has to be compiled, & after that
#include <fcntl.h>
#include <poll.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
extern char **environ;
static double now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e6 + t.tv_nsec / 1e3;
}
static void must(int ok, const char *what) {
	if (!ok) perror(what), exit(1);
}
static char b[1 << 20];
static struct stat st;
static int f, p[2], q[2];
static struct pollfd pf[20];

static void nothing(void) { umask(022); }
static void seek(void) { lseek(f, 0, SEEK_SET); }
static void cwd(void) { getcwd(b, sizeof b); }
static void stat1(void) { must(!stat("/bin/sh", &st), "stat"); }
static void stat8(void) { must(!stat("a/b/c/d/e/f/g/file", &st), "stat"); }
static void open1(void) { int d = open("file", O_RDONLY); must(d >= 0, "open"); close(d); }
static void read1(void) { must(pread(f, b, 1, 0) == 1, "read"); }
static void read4k(void) { must(pread(f, b, 4096, 0) == 4096, "read"); }
static void read64k(void) { must(pread(f, b, 65536, 0) == 65536, "read"); }
static void write64k(void) { must(pwrite(f, b, 65536, 0) == 65536, "write"); }
static void poll20(void) { poll(pf, 20, 0); }
static void pipe1(void) { must(write(p[1], b, 1) == 1 && read(p[0], b, 1) == 1, "pipe"); }
static void fork1(void) {
	pid_t c = fork();
	if (!c) _exit(0);
	must(c > 0 && waitpid(c, NULL, 0) == c, "fork");
}
static int run(char **v) {
	pid_t c;
	int s = 0;
	must(!posix_spawnp(&c, *v, NULL, NULL, v, environ) && waitpid(c, &s, 0) == c, *v);
	return s;
}
static void spawn1(void) { run((char *[]){ "true", NULL }); }

// us for one, with as many as take 30 ms
static void each(const char *name, void (*f)(void)) {
	double best = 1e9, t;
	int n = 1;
	for (;; n *= 2) {
		t = now();
		for (int i = 0; i < n; i++) f();
		if ((t = now() - t) > 15000) break;
	}
	for (int k = 0; k < 3; k++) {
		t = now();
		for (int i = 0; i < n; i++) f();
		t = (now() - t) / n;
		if (t < best) best = t;
	}
	printf("%-28s %10.2f us\n", name, best);
}
// MB in pieces of n from one process to another
static void stream(const char *name, int sock, int n, int mb) {
	double best = 1e9;
	for (int k = 0; k < 3; k++) {
		int d[2];
		must(!(sock ? socketpair(AF_UNIX, SOCK_STREAM, 0, d) : pipe(d)), "pipe");
		double t = now();
		pid_t c = fork();
		if (!c) {
			close(d[0]);
			for (long left = (long)mb << 20; left > 0; left -= n) must(write(d[1], b, n) == n, "write");
			_exit(0);
		}
		close(d[1]);
		long sum = 0;
		for (ssize_t r; (r = read(d[0], b, n)) > 0;) sum += r;
		must(sum == (long)mb << 20, "sum");
		waitpid(c, NULL, 0);
		close(d[0]);
		if ((t = now() - t) < best) best = t;
	}
	printf("%-28s %10.0f MB/s\n", name, mb * 1e6 / best);
}
// a byte there & back
static void pong(void) {
	must(!pipe(p) && !pipe(q), "pipe");
	pid_t c = fork();
	if (!c) {
		close(p[1]);
		while (read(p[0], b, 1) == 1) write(q[1], b, 1);
		_exit(0);
	}
	double best = 1e9;
	for (int k = 0; k < 3; k++) {
		double t = now();
		for (int i = 0; i < 2000; i++) must(write(p[1], b, 1) == 1 && read(q[0], b, 1) == 1, "pong");
		if ((t = (now() - t) / 2000) < best) best = t;
	}
	close(p[1]);
	waitpid(c, NULL, 0);
	printf("%-28s %10.2f us\n", "a byte to another & back", best);
}
// a file that grows, & so does os's memory
static void grow(void) {
	double best = 1e9;
	for (int k = 0; k < 3; k++) {
		double t = now();
		int d = open("big", O_CREAT | O_TRUNC | O_WRONLY, 0666);
		for (int i = 0; i < 512; i++) must(write(d, b, 65536) == 65536, "write");
		close(d);
		if ((t = now() - t) < best) best = t;
		unlink("big");
	}
	printf("%-28s %10.0f MB/s\n", "a new file of 32 MB", 32e6 / best);
}

int main(int c, char **v) {
	if (c > 2) {
		double t[4];
		close(2);
		for (int i = 0; i < 4; i++) {
			t[i] = now();
			run(v + 2);
			t[i] = now() - t[i];
		}
		double again = t[1] < t[2] ? t[1] : t[2];
		if (t[3] < again) again = t[3];
		printf("%-28s %10.1f ms, then %.1f\n", v[2], t[0] / 1e3, again / 1e3);
		return 0;
	}
	must((f = open("file", O_CREAT | O_RDWR, 0666)) >= 0 && write(f, b, 65536) == 65536, "file");
	strcpy(b, "a");
	for (char *s = "bcdefg"; mkdir(b, 0777), *s; s++) snprintf(b + strlen(b), sizeof b - strlen(b), "/%c", *s);
	strcat(b, "/file");
	close(open(b, O_CREAT, 0666));
	must(!pipe(p), "pipe");
	for (int i = 0; i < 20; i++) pf[i] = (struct pollfd){ p[0], POLLIN };
	each("umask", nothing);
	each("lseek", seek);
	each("getcwd", cwd);
	each("stat /bin/sh", stat1);
	each("stat a/b/c/d/e/f/g/file", stat8);
	each("open & close", open1);
	each("read 1 byte", read1);
	each("read 4 KB", read4k);
	each("read 64 KB", read64k);
	each("write 64 KB", write64k);
	each("poll 20", poll20);
	each("write & read 1 in a pipe", pipe1);
	close(p[0]), close(p[1]);
	pong();
	each("fork & wait", fork1);
	each("spawn true & wait", spawn1);
	stream("a pipe, 64 KB each", 0, 65536, 100);
	stream("a pipe, 512 bytes each", 0, 512, 10);
	stream("a socket, 64 KB each", 1, 65536, 100);
	grow();
}
