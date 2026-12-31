# the C functions. Numbers are from the spec's formulas & tables of Bessel functions
cat >x.c <<'X'
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <fmtmsg.h>
#include <ftw.h>
#include <limits.h>
#include <locale.h>
#include <math.h>
#include <ndbm.h>
#include <search.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <wchar.h>
#include <sys/ipc.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <spawn.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
extern char **environ;
static int cmp(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
static int near(double a, double b) { return fabs(a - b) <= 2e-15 * (fabs(b) > 1 ? fabs(b) : 1); }
static int seen, last, deep, sorted;
static void visit(const void *n, VISIT v, int level) {
	int k = **(int *const *)n;
	if (level > deep) deep = level;
	if (v != postorder && v != leaf) return;
	if (k <= last) sorted = 0;
	last = k;
	seen++;
}
static char log1[400];
static int file(const char *p, const struct stat *s, int type, struct FTW *w) {
	snprintf(log1 + strlen(log1), sizeof log1 - strlen(log1), "%s:%d%d%d ", p, type, w->base, w->level);
	return !strcmp(p + w->base, "stop") ? 7 : 0;
}
static int here(const char *p, const struct stat *s, int type, struct FTW *w) {
	struct stat t;
	return lstat(p + w->base, &t) || t.st_ino != s->st_ino ? 9 : 0;
}
static void sorting(void) {
	static int n[2000];
	void *root = NULL, *p;
	int k = 1;
	for (int i = 0; i < 2000; i++) { n[i] = i + 1; T(tsearch(&n[i], &root, cmp)); }
	p = tsearch(&k, &root, cmp);
	T(p && *(int **)p == n && tfind(&k, &root, cmp) == p);
	sorted = 1;
	twalk(root, visit);
	T(seen == 2000 && sorted && deep <= 14);
	// 7 & 2000 have no factor in common, so this takes each out once but the last 100
	for (int i = 0; i < 1900; i++) { k = i * 7 % 2000 + 1; T(tdelete(&k, &root, cmp)); T(!tfind(&k, &root, cmp)); }
	seen = last = deep = 0;
	twalk(root, visit);
	T(seen == 100 && sorted && deep <= 8);
	for (int i = 1900; i < 2000; i++) { k = i * 7 % 2000 + 1; T(tdelete(&k, &root, cmp)); }
	T(!root && !tdelete(&k, &root, cmp) && !tfind(&k, &root, cmp));

	static char names[500][8];
	T(hcreate(10));
	for (int i = 0; i < 500; i++) { snprintf(names[i], sizeof names[i], "k%d", i); T(hsearch((ENTRY){ names[i], &n[i] }, ENTER)); }
	ENTRY *e = hsearch((ENTRY){ "k77" }, FIND);
	T(e && e->data == &n[77] && !hsearch((ENTRY){ "x" }, FIND));
	hdestroy();
	int l[5] = { 4, 2, 9 };
	size_t c = 3;
	k = 9;
	T(lfind(&k, l, &c, sizeof k, cmp) == &l[2]);
	k = 5;
	T(!lfind(&k, l, &c, sizeof k, cmp) && lsearch(&k, l, &c, sizeof k, cmp) == &l[3] && c == 4 && l[3] == 5);
	struct q { struct q *next, *prev; } a, b, d;
	insque(&a, NULL);
	insque(&b, &a);
	insque(&d, &a);
	T(!a.prev && a.next == &d && d.next == &b && b.prev == &d && !b.next);
	remque(&d);
	T(a.next == &b && b.prev == &a);
}
static void numbers(void) {
	srand48(0);
	// X is 330e, so the next is 330e * 5deece66d + b
	unsigned long long x = 0x330eull * 0x5deece66d + 11;
	T(drand48() == (x & 0xffffffffffff) * 0x1p-48);
	unsigned short s[3] = { 0x330e, 0, 0 };
	T(nrand48(s) == (long)((x & 0xffffffffffff) >> 17) && s[0] == (x & 0xffff));
	unsigned short z[3] = { 1, 2, 3 }, *o = seed48(z);
	T(o[0] == (x & 0xffff) && o[1] == (x >> 16 & 0xffff));
	lcong48((unsigned short[7]){ 1, 0, 0, 3, 0, 0, 4 });
	T(mrand48() == 0 && lrand48() == 0 && drand48() == 79 * 0x1p-48);
	int neg = 0;
	srand48(1);
	for (int i = 0; i < 100; i++) { long v = mrand48(); neg += v < 0; T(lrand48() >= 0); }
	T(neg > 20 && neg < 80);

	char st[256], st2[8];
	long a = random(), b = random();
	srandom(1);
	T(random() == a && random() == b && a != b && a >= 0);
	char *was = initstate(5, st, 256);
	T(was && !initstate(1, st2, 7));
	a = random();
	T(initstate(5, st2, 8) == st);
	random();
	T(setstate(st) == st2);
	b = random();
	initstate(5, st, 256);
	T(random() == a && random() == b && setstate(was) == st);

	T(a64l("") == 0 && a64l("/") == 1 && a64l("./") == 64 && a64l("zzzzz/") == 0x7fffffff && !strcmp(l64a(64), "./") && !*l64a(0));
	T(a64l(l64a(123456789)) == 123456789);
	char sw[5] = "abcd";
	swab("1234", sw, 3);
	T(!strcmp(sw, "21cd") && ffsl(8) == 4 && !ffsll(0));

	setlocale(LC_ALL, "C.UTF-8");
	T(wcswidth(L"a漢b", 9) == 4 && wcswidth(L"a漢b", 1) == 1 && wcswidth(L"\a", 1) == -1);
	setlocale(LC_ALL, "C");

	T(near(j0(1), 0.7651976865579665) && near(j1(1), 0.44005058574493355) && near(jn(2, 1), 0.11490348493190047));
	T(near(j0(10), -0.24593576445134835) && near(j1(-10), -0.04347274616886144) && near(jn(5, 10), -0.23406152818679364));
	T(near(y0(1), 0.08825696421567697) && near(y1(1), -0.7812128213002887) && near(yn(2, 1), -1.6506826068162543));
	T(near(j0(100), 0.01998585030422312) && near(y0(100), -0.07724431336508315) && near(j1(100), -0.07714535201411216));
	T(near(jn(-3, 2), -jn(3, 2)) && fabs(jn(20, 1) / 3.873503008524658e-25 - 1) < 1e-13 && j0(0) == 1 && j1(0) == 0);
	// J1 Y0 - J0 Y1 is 2 / pi x, on both sides of where the way they're made changes
	for (double v = 0.01; v < 60; v *= 1.07) T(fabs((j1(v) * y0(v) - j0(v) * y1(v)) * v * M_PI / 2 - 1) < 1e-13);
	T(near(j0(24.999999999), j0(25.000000001) + 2e-9 * j1(25)) && near(y1(24.999999999), y1(25.000000001) - 2e-9 * (y0(25) - y1(25) / 25)));
	errno = 0;
	T(y0(0) == -HUGE_VAL && errno == ERANGE && yn(-1, 0) == HUGE_VAL && isnan(y1(-1)) && errno == EDOM && isnan(jn(3, NAN)));
}
static void times1(void) {
	struct tm t = { 0 };
	char *e;
	T((e = strptime("2024-02-29 13:07:09 rest", "%Y-%m-%d %T", &t)) && !strcmp(e, " rest"));
	T(t.tm_year == 124 && t.tm_mon == 1 && t.tm_mday == 29 && t.tm_hour == 13 && t.tm_min == 7 && t.tm_sec == 9 && t.tm_wday == 4 && t.tm_yday == 59);
	T((e = strptime("Sun Sep  9 01:46:40 2001", "%c", &t)) && !*e && mktime(&t) == 1000000000);
	T(strptime("12:30:00 AM", "%r", &t) && t.tm_hour == 0 && strptime("PM 12", "%p %I", &t) && t.tm_hour == 12);
	T(strptime("68", "%y", &t) && t.tm_year == 168 && strptime("69", "%y", &t) && t.tm_year == 69);
	T(strptime("19 05", "%C %y", &t) && t.tm_year == 5 && strptime("+12024-01-02", "%F", &t) && t.tm_year == 10124);
	T(strptime("monday JUNE 366", "%a %b %j", &t) && t.tm_wday == 1 && t.tm_mon == 5 && t.tm_yday == 365);
	T(!strptime("13", "%m", &t) && !strptime("x", "%d", &t) && !strptime("24", "%H", &t) && strptime("a%", "a%%", &t));
	unsetenv("DATEMSK");
	T(!getdate("x") && getdate_err == 1);
	setenv("DATEMSK", "nosuch", 1);
	T(!getdate("x") && getdate_err == 2);
	FILE *f = fopen("masks", "w");
	fputs("%m/%d/%Y %H:%M\n%A\n%B\n%H:%M\n%d %b %Y\n", f);
	fclose(f);
	setenv("DATEMSK", "masks", 1);
	time_t now = time(NULL);
	struct tm n = *gmtime(&now), *g;
	g = getdate("  2/29/2024   6:05 ");
	T(g && g->tm_mon == 1 && g->tm_mday == 29 && g->tm_hour == 6 && g->tm_min == 5 && !g->tm_sec && g->tm_wday == 4);
	T(!getdate("31 feb 2023") && getdate_err == 8 && !getdate("what") && getdate_err == 7);
	g = getdate("friday");
	T(g && g->tm_wday == 5 && mktime(g) - now < 7 * 86400 + 60 && mktime(g) - now >= -60);
	g = getdate("january");
	T(g && g->tm_mon == 0 && g->tm_mday == 1 && g->tm_year == n.tm_year + (n.tm_mon > 0));
}
static void files(void) {
	mkdir("d", 0755);
	mkdir("d/s", 0755);
	close(creat("d/s/f", 0644));
	symlink("..", "d/s/up");
	symlink("gone", "d/s/z");
	T(!nftw("d/", file, 4, FTW_PHYS) && strstr(log1, "d/s:121 ") && strstr(log1, "d/s/f:042 ") && strstr(log1, "d/s/up:442 ") && !strncmp(log1, "d/:100 ", 7));
	*log1 = 0;
	T(!nftw("d", file, 1, 0) && strstr(log1, "d/s/up:142 ") && strstr(log1, "d/s/z:642 "));
	*log1 = 0;
	T(!nftw("d", file, 1, FTW_DEPTH) && !strstr(log1, "up") && !strcmp(log1 + strlen(log1) - 6, "d:500 "));
	char a[200], b[200];
	getcwd(a, 200);
	T(!nftw("d", here, 9, FTW_PHYS | FTW_CHDIR) && getcwd(b, 200) && !strcmp(a, b));
	T(nftw("none", file, 9, 0) == -1 && errno == ENOENT);
	close(creat("d/stop", 0644));
	T(nftw("d", file, 9, FTW_PHYS) == 7);
	DIR *o = opendir("d/s");
	long at[6];
	char names[6][9];
	struct dirent *e;
	int k = 0;
	for (; k < 6 && (at[k] = telldir(o), e = readdir(o)); k++) strcpy(names[k], e->d_name);
	T(k == 5);
	while (k--) {
		seekdir(o, at[k]);
		T(telldir(o) == at[k] && (e = readdir(o)) && !strcmp(e->d_name, names[k]));
	}
	closedir(o);
	T(ftok("d", 1) != -1 && ftok("d", 1) != ftok("d", 2) && ftok("d", 1) != ftok("d/s", 1) && ftok("none", 1) == -1);

	int p[2];
	char x[3] = { 0 }, y[4] = { 0 };
	T(!pipe(p) && writev(p[1], (struct iovec[]){ { "ab", 2 }, { "", 0 }, { "cde", 3 } }, 3) == 5);
	T(readv(p[0], (struct iovec[]){ { x, 2 }, { y, 3 } }, 2) == 5 && !strcmp(x, "ab") && !strcmp(y, "cde"));
	/* as many parts as there can be, & what's past the end of an answer stays as it was */
	{
		static struct iovec v[1025];
		static char from[1025], to[1025];
		int i;
		for (i = 0; i < 1025; i++) from[i] = i * 7, v[i].iov_base = from + i, v[i].iov_len = 1;
		T(writev(p[1], v, 1024) == 1024 && writev(p[1], v, 1025) == -1 && errno == EINVAL);
		for (i = 0; i < 1025; i++) v[i].iov_base = to + i;
		T(readv(p[0], v, 1024) == 1024 && !memcmp(from, to, 1024));
		memset(to, 'x', 9);
		T(write(p[1], "abc", 3) == 3 && read(p[0], to, 9) == 3 && !memcmp(to, "abcxxxxxx", 9));
	}
	/* large parts, split elsewhere when they're read */
	{
		static char from[200000], to[200000];
		int i, f = open("parts", O_RDWR | O_CREAT | O_TRUNC, 0600);
		for (i = 0; i < 200000; i++) from[i] = i * 7 + i / 999;
		T(writev(f, (struct iovec[]){ { from, 1 }, { from + 1, 0 }, { from + 1, 70000 }, { from + 70001, 129999 } }, 4) == 200000);
		T(lseek(f, 0, SEEK_SET) == 0 && readv(f, (struct iovec[]){ { to, 65537 }, { to + 65537, 65535 }, { to, 0 }, { to + 131072, 68928 } }, 4) == 200000);
		T(!memcmp(from, to, 200000));
		T(pwrite(f, "end", 3, 300000) == 3 && pread(f, to, 200000, 199999) == 100004 && to[0] == from[199999] && !to[1] && !to[100000] && !memcmp(to + 100001, "end", 3));
		T(!close(f) && !unlink("parts"));
	}
	T(writev(p[1], NULL, 0) == -1 && errno == EINVAL && writev(99, (struct iovec[]){ { "", 0 } }, 1) == -1 && errno == EBADF);
	// a datagram stays whole
	T(!socketpair(AF_UNIX, SOCK_DGRAM, 0, p) && writev(p[0], (struct iovec[]){ { "ab", 2 }, { "", 0 }, { "cde", 3 } }, 3) == 5 && read(p[1], y, 4) == 4 && !memcmp(y, "abcd", 4));
	struct stat st;
	sync();
	T(!mknod("fifo", S_IFIFO | 0600, 0) && !stat("fifo", &st) && S_ISFIFO(st.st_mode) && mknod("reg", S_IFCHR, 0) == -1);
}
static void dbm(void) {
	static char big[1100];
	DBM *b = dbm_open("base", O_RDWR | O_CREAT, 0644);
	T(b && !access("base.pag", 0) && !access("base.dir", 0));
	char k[20], v[40];
	for (int i = 0; b && i < 3000; i++) {
		snprintf(k, sizeof k, "key%d", i);
		snprintf(v, sizeof v, "value %d", i * 3);
		T(!dbm_store(b, (datum){ k, strlen(k) }, (datum){ v, strlen(v) + 1 }, DBM_INSERT));
	}
	T(dbm_store(b, (datum){ "key7", 4 }, (datum){ "new", 4 }, DBM_INSERT) == 1);
	T(!dbm_store(b, (datum){ "key8", 4 }, (datum){ "new", 4 }, DBM_REPLACE) && !dbm_delete(b, (datum){ "key9", 4 }));
	T(dbm_delete(b, (datum){ "key9", 4 }) < 0 && !dbm_error(b));
	memset(big, 'b', sizeof big);
	for (int i = 0; i < 30; i++) T(!dbm_store(b, (datum){ &i, sizeof i }, (datum){ big, 1019 }, DBM_INSERT));
	dbm_close(b);
	b = dbm_open("base", O_RDONLY, 0);
	int bad1 = 0, n = 0;
	for (int i = 0; i < 3000; i++) {
		snprintf(k, sizeof k, "key%d", i);
		snprintf(v, sizeof v, "value %d", i * 3);
		datum d = dbm_fetch(b, (datum){ k, strlen(k) });
		bad1 += i == 9 ? d.dptr != NULL : !d.dptr || strcmp(d.dptr, i == 8 ? "new" : v);
	}
	for (datum d = dbm_firstkey(b); d.dptr; d = dbm_nextkey(b)) n++;
	T(!bad1 && n == 3029);
	n = 3;
	T(dbm_fetch(b, (datum){ &n, sizeof n }).dsize == 1019);
	T(dbm_store(b, (datum){ "a", 1 }, (datum){ "b", 1 }, DBM_REPLACE) < 0 && dbm_error(b) && !dbm_clearerr(b) && !dbm_error(b));
	dbm_close(b);
	T(!dbm_open("base", O_RDWR | O_CREAT | O_EXCL, 0644) && !dbm_open("nobase", O_RDWR, 0));
}
static void procs(void) {
	pid_t p;
	siginfo_t i;
	T(!posix_spawnp(&p, "sh", NULL, NULL, (char *[]){ "sh", "-c", "exit 5", NULL }, environ));
	T(!waitid(P_PID, p, &i, WEXITED) && i.si_pid == p && i.si_status == 5 && i.si_signo == SIGCHLD && i.si_code == CLD_EXITED);
	T(waitid(P_ALL, 0, &i, WEXITED) == -1 && errno == ECHILD);
	T(!posix_spawnp(&p, "sleep", NULL, NULL, (char *[]){ "sleep", "9", NULL }, environ));
	T(!waitid(P_ALL, 0, &i, WEXITED | WNOHANG) && !i.si_pid && !i.si_signo && !kill(p, SIGTERM) && !waitid(P_ALL, 0, &i, WEXITED) && i.si_pid == p);
	T(getsid(0) > 0 && getsid(getpid()) == getsid(0) && getsid(99999) == -1 && errno == ESRCH);
	int lk = open("lk", O_RDWR | O_CREAT, 0644), dd = open(".", O_RDONLY);
	T(!lockf(lk, F_LOCK, 0) && !lockf(lk, F_TLOCK, 5) && !lockf(lk, F_TEST, 0) && !lockf(lk, F_ULOCK, 0) && lockf(lk, 9, 0) == -1 && errno == EINVAL);
	T(!mknodat(dd, "nod", S_IFIFO | 0600, 0) && !unlink("nod") && !unlink("lk") && !close(lk) && !close(dd));
	T(killpg(99999, 0) == -1 && errno == ESRCH);
	struct timeval tv[2] = {{ 5, 6 }, { 7, 8 }};
	struct stat us;
	T(!close(creat("ut", 0600)) && !utimes("ut", tv) && !stat("ut", &us) && us.st_atim.tv_sec == 5 && us.st_atim.tv_nsec == 6000 && us.st_mtim.tv_sec == 7 && us.st_mtim.tv_nsec == 8000);
	tv[1].tv_usec = 1000000;
	T(utimes("ut", tv) == -1 && errno == EINVAL && !utimes("ut", 0) && !stat("ut", &us) && us.st_mtim.tv_sec > 7 && !unlink("ut") && utimes("ut", 0) == -1 && errno == ENOENT);
	struct rusage r;
	T(!getrusage(RUSAGE_SELF, &r) && r.ru_utime.tv_sec * 1000000 + r.ru_utime.tv_usec > 0 && !getrusage(RUSAGE_CHILDREN, &r) && getrusage(9, &r) == -1 && errno == EINVAL);
	T(gethostid() == gethostid());
	T(!setreuid(-1, 0) && !setregid(0, -1) && !setresuid(-1, -1, -1) && !setresgid(0, 0, 0) && setreuid(0, 5) == -1 && errno == EINVAL && setresgid(-1, 5, 0) == -1 && errno == EINVAL);
	T(near(M_SQRT3 * M_SQRT1_3, 1) && near(M_1_SQRTPI * M_1_SQRTPI * M_PI, 1) && near(M_PHI * M_PHI, M_PHI + 1) && M_EGAMMA > .5772 && M_EGAMMA < .5773);
	struct sigaction sa = { .sa_handler = SIG_IGN };
	T(!sigaction(SIGSYS, &sa, NULL) && !raise(SIGSYS) && !sigaction(SIGVTALRM, &sa, NULL) && !raise(SIGVTALRM) && TRAP_BRKPT != TRAP_TRACE);
	T(!((ONLCR | OCRNL | ONOCR | ONLRET | OFILL | OFDEL | NLDLY | CRDLY | TABDLY | BSDLY | VTDLY | FFDLY) & OPOST) && TAB3 == TABDLY);
	int kid, ks;
	T(NZERO == 20 && !setpriority(PRIO_PROCESS, 0, 3) && getpriority(PRIO_PROCESS, 0) == 3 && getpriority(PRIO_PROCESS, getpid()) == 3 && nice(2) == 5);
	errno = 0;
	T(nice(-6) == -1 && !errno && getpriority(PRIO_PROCESS, 0) == -1 && !errno);
	T(!setpriority(PRIO_PROCESS, 0, -999) && getpriority(PRIO_PROCESS, 0) == -NZERO && nice(999) == NZERO - 1 && !setpriority(PRIO_PROCESS, 0, 4));
	// a child starts with its parent's. The least in a group or of a user counts
	if (!(kid = fork())) { setpgid(0, 0); pause(); _exit(0); }
	T(kid > 0 && !setpgid(kid, kid) && getpriority(PRIO_PGRP, kid) == 4 && !setpriority(PRIO_PGRP, kid, -7) && getpriority(PRIO_PROCESS, kid) == -7);
	T(getpriority(PRIO_PROCESS, 0) == 4 && getpriority(PRIO_USER, 0) <= -7 && getpriority(PRIO_USER, getuid()) <= -7);
	T(!kill(kid, SIGKILL) && waitpid(kid, &ks, 0) == kid && getpriority(PRIO_PROCESS, kid) == -1 && errno == ESRCH && setpriority(PRIO_PROCESS, kid, 0) == -1 && errno == ESRCH);
	errno = 0;
	T(getpriority(9, 0) == -1 && errno == EINVAL && setpriority(-1, 0, 0) == -1 && errno == EINVAL);
	errno = 0;
	T(getpriority(PRIO_PROCESS, -5) == -1 && errno == EINVAL && setpriority(PRIO_PGRP, -5, 0) == -1 && errno == EINVAL && !setpriority(PRIO_PROCESS, 0, 0));
}
int main(void) {
	sorting();
	numbers();
	times1();
	files();
	dbm();
	procs();
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o x x.c -l m
ok 0 'all right\n' ./x </dev/null
cat >m.c <<'X'
#include <fmtmsg.h>
int main(void) {
	return fmtmsg(MM_PRINT, "XSI:cat", MM_ERROR, "illegal option", "refer to cat in user's reference manual", "XSI:cat:001") != MM_OK
		|| fmtmsg(MM_PRINT, "nocolon", MM_ERROR, "a", "b", "c") != MM_NOTOK || fmtmsg(MM_PRINT, 0, MM_INFO, "just this", 0, 0);
}
X
ok 0 '' c17 -o m m.c
ok 0 "XSI:cat: ERROR: illegal option\nTO FIX: refer to cat in user's reference manual XSI:cat:001\nINFO: just this\n" sh -c './m 2>&1'
ok 0 "ERROR: illegal option\nTO FIX: refer to cat in user's reference manual\nINFO: just this\n" sh -c 'MSGVERB=severity:text:action ./m 2>&1'
cat >c.c <<'Y'
#include <fmtmsg.h>
int main(void) { return fmtmsg(MM_CONSOLE, "XSI:cat", MM_INFO, "to the console", 0, 0); }
Y
ok 0 '' c17 -o c c.c
ok 0 '' ./c
