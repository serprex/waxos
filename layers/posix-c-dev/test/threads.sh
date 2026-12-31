# libc used by many threads at once
cat >start.h <<'X'
#include <errno.h>
#include <fcntl.h>
#include <locale.h>
#include <pwd.h>
#include <regex.h>
#include <setjmp.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <wchar.h>
_Import("waxos", "thread_exit") int thread_exit(_Atomic int *);
_Import("waxos", "thread_wait32") int thread_wait32(_Atomic int *, int, long long);
int __thread_new(void (*)(void *), void *, void *, void *, void *, int *);
extern char __tls_image[], __tls_filled[], __tls_size[], __tls_align[];
enum { N = 4 };
static _Atomic int bad, live[N];
#define T(e) do if (!(e)) { dprintf(1, "line %d: %s, %s\n", __LINE__, #e, strerror(errno)); bad = 1; } while (0)
static void (*job)(int);
static void run(void *x) {
	job((int)x);
	thread_exit(&live[(int)x]);
}
static void start(void (*f)(int)) {
	int filled = (int)__tls_filled, size = (int)__tls_size, align = (int)__tls_align;
	job = f;
	for (int i = 0; i < N; i++) {
		int id;
		char *stack = malloc(65536 + 16), *own = calloc(1, size + align);
		own = (char *)(((int)own + align - 1) & -align);
		memcpy(own, __tls_image, filled);
		live[i] = 1;
		T(!__thread_new(run, (void *)i, (char *)((int)(stack + 65536) & -16), stack, own, &id));
	}
}
static void join(void) { for (int i = 0; i < N; i++) while (live[i]) thread_wait32(&live[i], 1, 0); }
X

cat >heap.c <<'X'
#include "start.h"
enum { MANY = 40 };
static int whole(const char *p, int n, char c) {
	while (n && p[n - 1] == c) n--;
	return !n;
}
static void job1(int me) {
	char *p[MANY] = { 0 };
	int n[MANY] = { 0 };
	unsigned r = me + 1;
	for (int i = 0; i < 12000; i++) {
		r = r * 1103515245 + 12345;
		int k = (r >> 8) % MANY, size = i % 500 ? (r >> 16) % 700 : 200000, how = (r >> 28) % 4;
		char c = me * MANY + k;
		if (!whole(p[k], n[k], c)) { T(!"changed"); break; }
		if (how == 0) {
			char *q = realloc(p[k], size + 1);
			T(q && whole(q, n[k] < size ? n[k] : size, c));
			p[k] = q;
		} else {
			free(p[k]);
			p[k] = how == 1 ? calloc(1, size + 1) : how == 2 ? aligned_alloc(64, size + 1) : malloc(size + 1);
			T(p[k] && (how != 1 || whole(p[k], size + 1, 0)) && (how != 2 || !((int)p[k] & 63)));
		}
		memset(p[k], c, n[k] = size);
	}
	for (int i = 0; i < MANY; i++) free(p[i]);
}
int main(void) {
	start(job1);
	join();
	return bad;
}
X
ok 0 '' c17 -o heap heap.c
ok 0 '' ./heap

cat >files.c <<'X'
#include "start.h"
enum { LINES = 1500, OPENS = 60 };
static FILE *out, *in;
static _Atomic int seen[N * LINES];
static void put(int me) {
	for (int i = 0; i < LINES; i++) {
		int n = me * LINES + i;
		if (i % 5 == 0) {
			flockfile(out);
			fprintf(out, "%d ", n);
			for (char *s = "line"; *s; s++) putc_unlocked(*s, out);
			putc(' ', out);
			fputs("of text\n", out);
			funlockfile(out);
		} else if (i % 5 == 1) {
			char b[40];
			fwrite(b, 1, snprintf(b, sizeof b, "%d line of text\n", n), out);
		} else if (i % 5 == 2) fwprintf(out, L"%d %ls of text\n", n, L"line");
		else fprintf(out, "%d line of %s\n", n, "text");
		if (i % 400 == 0) T(!fflush(i % 800 ? out : NULL));
	}
}
static void get(int me) {
	char *s = NULL, b[100], t[100];
	size_t cap = 0;
	for (int i = 0; ; i++) {
		if (i & 1) { if (!fgets(b, sizeof b, in)) break; }
		else if (getline(&s, &cap, in) < 0) break;
		else strcpy(b, s);
		int n = atoi(b);
		snprintf(t, sizeof t, "%d line of text\n", n);
		T(n >= 0 && n < N * LINES && !strcmp(b, t));
		if (n >= 0 && n < N * LINES) seen[n]++;
	}
	T(feof(in));
	free(s);
}
// fopen & fclose while a stream is locked & another thread flushes them all
static void many(int me) {
	char name[20], b[20];
	snprintf(name, sizeof name, "own%d", me);
	for (int i = 0; i < OPENS; i++) {
		if (me == 0) { T(!fflush(NULL)); continue; }
		if (me == 1) flockfile(out);
		FILE *f = fopen(name, "w+");
		T(f && fprintf(f, "%d %d", me, i) > 0);
		if (me == 1) { putc('x', out); funlockfile(out); }
		rewind(f);
		int x = -1, y = -1;
		T(fscanf(f, "%d %d", &x, &y) == 2 && x == me && y == i);
		f = freopen(name, "a", f);
		T(f && fputs("more", f) >= 0 && !fclose(f));
		if (me == 2 && i % 20 == 0) {
			f = popen("echo hi", "r");
			T(f && fgets(b, 20, f) && !strcmp(b, "hi\n") && !pclose(f));
		}
	}
	T(ftrylockfile(stdin) == 0);
	funlockfile(stdin);
}
int main(void) {
	// a lock from before there were threads counts
	T((out = fopen("text", "w")) != NULL);
	flockfile(out);
	fputs("", out);
	start(put);
	int some = 0;
	for (int i = 0; i < 20; i++) { nanosleep(&(struct timespec){ 0, 1000000 }, NULL); some |= ftello(out); }
	T(!some);
	funlockfile(out);
	join();
	T(!fclose(out) && (in = fopen("text", "r")));
	start(get);
	join();
	for (int i = 0; i < N * LINES; i++) if (seen[i] != 1) { T(!"each line once"); break; }
	fclose(in);
	out = fopen("text", "w");
	start(many);
	join();
	T(ftello(out) == OPENS);
	return bad;
}
X
ok 0 '' c17 -o files files.c
ok 0 '' ./files

# fds, modes of new files, & starting programs
cat >fds.c <<'X'
#include "start.h"
extern char **environ;
static ino_t inode(int fd) { struct stat s; return fstat(fd, &s) ? 0 : s.st_ino; }
static void job1(int me) {
	static const int modes[N] = { 0600, 0644, 0755, 0400 };
	char name[20], dir[20], b[20];
	struct stat s;
	snprintf(name, sizeof name, "f%d", me);
	for (int i = 0; i < 300; i++) {
		unlink(name);
		int f = open(name, O_RDWR | O_CREAT | O_EXCL, modes[me]), g = dup(f), p[2];
		ino_t n = inode(f);
		T(f >= 0 && !fstat(f, &s) && (s.st_mode & 0777) == modes[me] && inode(g) == n);
		T(dup2(f, 500 + me) == 500 + me && !close(f) && inode(500 + me) == n);
		T(!pipe(p) && dup2(p[1], g) == g && !close(p[1]) && write(g, name, 3) == 3 && read(p[0], b, 9) == 3 && !strcmp(b, name));
		T(!close(p[0]) && !close(g) && inode(500 + me) == n);
	}
	T(!close(500 + me));
	snprintf(dir, sizeof dir, "d%d", me);
	T(!mkdir(dir, 0700) && !stat(dir, &s) && (s.st_mode & 0777) == 0700);
	for (int i = 0; i < 5; i++) {
		// it starts in a dir of its own, & we stay where we are
		posix_spawn_file_actions_t a;
		pid_t pid;
		int st, f;
		char *v[] = { "sh", "-c", "echo $1; cat ../start.h | sed -n 1p; test ! -e start.h", "sh", dir, NULL };
		posix_spawn_file_actions_init(&a);
		posix_spawn_file_actions_addchdir(&a, dir);
		posix_spawn_file_actions_addopen(&a, 1, "out", O_WRONLY | O_CREAT | O_TRUNC, 0600);
		T(!posix_spawnp(&pid, "sh", &a, NULL, v, environ) && waitpid(pid, &st, 0) == pid && !st);
		posix_spawn_file_actions_destroy(&a);
		char out[20], want[40], got[40] = "";
		snprintf(out, sizeof out, "%s/out", dir);
		snprintf(want, sizeof want, "%s\n#include <errno.h>\n", dir);
		T((f = open(out, O_RDONLY)) >= 0 && read(f, got, 39) > 0 && !strcmp(got, want) && !close(f) && !access("start.h", F_OK));
	}
}
int main(void) {
	umask(022);
	start(job1);
	join();
	int f = dup(0);
	T(umask(0) == 022 && f == 3);
	return bad;
}
X
ok 0 '' c17 -o fds fds.c
ok 0 '' ./fds

# what each thread has to itself, & all the rest
cat >rest.c <<'X'
#include "start.h"
#include <libintl.h>
static _Atomic int left;
static regex_t shared;
static _Atomic int timers[33];
static void last(void) { left--; }
static void done(void) { if (left) dprintf(1, "%d left\n", left); }
static void hear(int s) { }
static jmp_buf *_Atomic where[N];
static void away(jmp_buf b, int depth, int v) {
	jmp_buf own;
	if (depth && !setjmp(own)) away(b, depth - 1, v);
	longjmp(b, v);
}
static void job1(int me) {
	char b[100], t[100];
	locale_t l = newlocale(LC_ALL_MASK, me & 1 ? "C.UTF-8" : "C", (locale_t)0);
	uselocale(l);
	left += 20;
	for (int i = 0; i < 20; i++) T(!atexit(last));
	for (int i = 0; i < 400; i++) {
		double d = 1 / (me * 400 + i + 3.), e;
		T(sprintf(b, "%.30e", d) == 36 && (e = strtod(b, NULL)) == d);
		snprintf(t, sizeof t, "Unknown error %d", 1000 + i * N + me);
		T(!strcmp(strerror(1000 + i * N + me), t));
		T(MB_CUR_MAX == (me & 1 ? 4 : 1));

		regmatch_t m[3];
		regex_t r;
		snprintf(b, sizeof b, "%*sab%dab%d", i % 7, "", me, me);
		T(!regexec(&shared, b, 3, m, 0) && m[0].rm_so == i % 7 && m[1].rm_eo == i % 7 + 3);
		T(regexec(&shared, "ab1ab2", 0, NULL, 0) == REG_NOMATCH);
		if (i % 8 == 0) {
			snprintf(t, sizeof t, "(%d|x)[e-g]{2}\\1", me);
			T(!regcomp(&r, t, REG_EXTENDED) && regexec(&r, b, 0, NULL, 0) == REG_NOMATCH);
			snprintf(b, sizeof b, "%dfe%d", me, me);
			T(!regexec(&r, b, 0, NULL, 0));
			regfree(&r);
		}
		jmp_buf j;
		volatile int times = 0;
		int v = setjmp(j);
		if (!v) away(j, 3, i + 1);
		T(v == i + 1 && !times++);

		struct tm tm;
		time_t at = me * 100000000 + i;
		T(gmtime_r(&at, &tm) && strftime(b, 100, "%s", &tm) >= 0 && mktime(&tm) == at);
	}
	for (int i = 0; i < 20; i++) {
		struct passwd p, *q;
		T(!getpwnam_r("root", &p, b, 100, &q) && q == &p && !strcmp(p.pw_name, "root") && !p.pw_uid);
		snprintf(t, sizeof t, "domain%d", me);
		T(!strcmp(bindtextdomain(t, "/tmp"), "/tmp") && !strcmp(bindtextdomain(t, NULL), "/tmp"));
		T(!strcmp(dgettext(t, "none"), "none"));
	}
	T(random() >= 0);
	for (int i = 0; i < 6; i++) {
		timer_t x;
		T(!timer_create(CLOCK_MONOTONIC, &(struct sigevent){ .sigev_notify = SIGEV_NONE }, &x) && !timers[(int)x]++);
	}
	int s = (int[]){ SIGUSR1, SIGUSR2, SIGHUP, SIGTERM }[me];
	for (int i = 0; i < 100; i++) T(signal(s, hear) == SIG_DFL && signal(s, SIG_DFL) == hear);
	for (int i = 0; i < 5; i++) {
		pid_t p = fork();
		if (!p) {
			// others may have had any lock
			char *a = malloc(100);
			FILE *f = fopen("/dev/null", "w");
			_exit(a && f && fputs("a", f) >= 0 && !atexit(last) ? 7 : 1);
		}
		int st;
		T(p > 0 && waitpid(p, &st, 0) == p && WIFEXITED(st) && WEXITSTATUS(st) == 7);
	}
}
static void leave(int me) { exit(bad); }
int main(void) {
	T(!atexit(done) && !regcomp(&shared, "(ab.)\\1", REG_EXTENDED));
	start(job1);
	join();
	T(MB_CUR_MAX == 1 && setlocale(LC_ALL, "C.UTF-8") && MB_CUR_MAX == 4);
	// all at once, but the functions run once
	start(leave);
	join();
	return 1;
}
X
ok 0 '' c17 -o rest rest.c
ok 0 '' ./rest
