#include "wax.h"
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
#include <fcntl.h>
#include <inttypes.h>
#include <sys/stat.h>

extern char **environ;

static void (*exits[32])(void), (*quicks[32])(void);
static void (**more)(void);
static int nexit, nmore, nquick;

static void runexits(void) {
	// one may add others
	for (void (*f)(void);;) {
		LOCK(L_EXITS);
		f = nmore ? more[--nmore] : nexit ? exits[--nexit] : NULL;
		UNLOCK(L_EXITS);
		if (!f) return;
		f();
	}
}
int atexit(void (*f)(void)) {
	int r = 0;
	LOCK(L_EXITS);
	__atexits = runexits;
	if (nexit < 32) exits[nexit++] = f;
	else {
		void (**m)(void) = realloc(more, (nmore + 1) * sizeof *m);
		if (m) {
			more = m;
			more[nmore++] = f;
		} else r = -1;
	}
	UNLOCK(L_EXITS);
	return r;
}
int at_quick_exit(void (*f)(void)) {
	LOCK(L_EXITS);
	int r = nquick == 32 ? -1 : 0;
	if (!r) quicks[nquick++] = f;
	UNLOCK(L_EXITS);
	return r;
}
_Noreturn void quick_exit(int c) {
	for (void (*f)(void);;) {
		LOCK(L_EXITS);
		f = nquick ? quicks[--nquick] : NULL;
		UNLOCK(L_EXITS);
		if (!f) _Exit(c);
		f();
	}
}
_Noreturn void abort(void) {
	// held or not, its handler runs
	sigset_t m = 1ull << SIGABRT;
	sigprocmask(SIG_UNBLOCK, &m, NULL);
	raise(SIGABRT);
	_Exit(134);
}

static int owned; // environ is from malloc, so it can grow

static int find(const char *n, size_t l) {
	for (int i = 0; environ && environ[i]; i++)
		if (!strncmp(environ[i], n, l) && environ[i][l] == '=') return i;
	return -1;
}
char *getenv(const char *n) {
	size_t l = strlen(n);
	int i = find(n, l);
	return i < 0 ? NULL : environ[i] + l + 1;
}
// no program has more rights than who runs it
char *secure_getenv(const char *n) { return getenv(n); }
static int setstr(char *s, size_t l) {
	int i = find(s, l);
	if (i >= 0) { environ[i] = s; return 0; }
	int n = 0;
	while (environ && environ[n]) n++;
	char **e = owned ? realloc(environ, (n + 2) * sizeof *e) : malloc((n + 2) * sizeof *e);
	if (!e) return -1;
	if (!owned && n) memcpy(e, environ, n * sizeof *e);
	owned = 1;
	environ = e;
	e[n] = s;
	e[n + 1] = NULL;
	return 0;
}
int putenv(char *s) {
	char *eq = strchr(s, '=');
	return eq ? setstr(s, eq - s) : unsetenv(s);
}
int setenv(const char *n, const char *v, int over) {
	size_t l = strlen(n);
	if (!l || strchr(n, '=')) { errno = EINVAL; return -1; }
	if (!over && find(n, l) >= 0) return 0;
	char *s = malloc(l + strlen(v) + 2);
	if (!s) return -1;
	memcpy(s, n, l);
	s[l] = '=';
	strcpy(s + l + 1, v);
	return setstr(s, l);
}
int unsetenv(const char *n) {
	size_t l = strlen(n);
	if (!l || strchr(n, '=')) { errno = EINVAL; return -1; }
	for (int i; (i = find(n, l)) >= 0;)
		do environ[i] = environ[i + 1]; while (environ[i++]);
	return 0;
}

static unsigned long long seed = 1;
int rand(void) {
	seed = seed * 6364136223846793005ull + 1;
	return seed >> 33;
}
void srand(unsigned s) { seed = s; }

int abs(int v) { return v < 0 ? -v : v; }
long labs(long v) { return v < 0 ? -v : v; }
long long llabs(long long v) { return v < 0 ? -v : v; }
intmax_t imaxabs(intmax_t v) { return v < 0 ? -v : v; }
div_t div(int a, int b) { return (div_t){ a / b, a % b }; }
ldiv_t ldiv(long a, long b) { return (ldiv_t){ a / b, a % b }; }
lldiv_t lldiv(long long a, long long b) { return (lldiv_t){ a / b, a % b }; }
imaxdiv_t imaxdiv(intmax_t a, intmax_t b) { return (imaxdiv_t){ a / b, a % b }; }

void *bsearch(const void *k, const void *base, size_t n, size_t w, int (*cmp)(const void *, const void *)) {
	const char *p = base;
	while (n) {
		const char *m = p + n / 2 * w;
		int c = cmp(k, m);
		if (!c) return (void *)m;
		if (c > 0) { p = m + w; n -= n / 2 + 1; }
		else n /= 2;
	}
	return NULL;
}

// Heap sort: it's never slow & needs no memory
typedef int (*Cmp)(const void *, const void *, void *);
static void swap(char *a, char *b, size_t w) {
	for (; w >= 4; w -= 4, a += 4, b += 4) { int t = *(int *)a; *(int *)a = *(int *)b; *(int *)b = t; }
	for (; w; w--, a++, b++) { char t = *a; *a = *b; *b = t; }
}
static void sift(char *p, size_t i, size_t n, size_t w, Cmp cmp, void *x) {
	for (size_t k; (k = 2 * i + 1) < n; i = k) {
		if (k + 1 < n && cmp(p + k * w, p + (k + 1) * w, x) < 0) k++;
		if (cmp(p + i * w, p + k * w, x) >= 0) return;
		swap(p + i * w, p + k * w, w);
	}
}
void qsort_r(void *base, size_t n, size_t w, Cmp cmp, void *x) {
	char *p = base;
	if (n < 2) return;
	if (n < 12) {
		for (size_t i = 1; i < n; i++)
			for (size_t j = i; j && cmp(p + (j - 1) * w, p + j * w, x) > 0; j--) swap(p + (j - 1) * w, p + j * w, w);
		return;
	}
	for (size_t i = n / 2; i--;) sift(p, i, n, w, cmp, x);
	while (--n) {
		swap(p, p + n * w, w);
		sift(p, 0, n, w, cmp, x);
	}
}
static int plain(const void *a, const void *b, void *f) { return ((int (*)(const void *, const void *))f)(a, b); }
void qsort(void *p, size_t n, size_t w, int (*cmp)(const void *, const void *)) { qsort_r(p, n, w, plain, (void *)cmp); }

// Puts random letters for the XXXXXX at the end of t
static int fill(char *t) {
	size_t n = strlen(t);
	if (n < 6 || strcmp(t + n - 6, "XXXXXX")) { errno = EINVAL; return -1; }
	return 0;
}
static void letters(char *t) {
	unsigned char r[6];
	__wasi_random_get(r, 6);
	for (int i = 0; i < 6; i++) t[strlen(t) - 6 + i] = "abcdefghijklmnopqrstuvwxyzABCDEF"[r[i] & 31];
}
int mkostemp(char *t, int fl) {
	if (fill(t)) return -1;
	for (int i = 0; i < 100; i++) {
		letters(t);
		int fd = open(t, (fl & ~O_ACCMODE) | O_RDWR | O_CREAT | O_EXCL, 0600);
		if (fd >= 0 || errno != EEXIST) return fd;
	}
	return -1;
}
int mkstemp(char *t) { return mkostemp(t, 0); }
char *mkdtemp(char *t) {
	if (fill(t)) return NULL;
	for (int i = 0; i < 100; i++) {
		letters(t);
		if (!mkdir(t, 0700)) return t;
		if (errno != EEXIST) return NULL;
	}
	return NULL;
}

int getsubopt(char **s, char *const *keys, char **val) {
	char *p = *s, *e = p + strcspn(p, ",");
	*s = *e ? e + 1 : e;
	*e = 0;
	*val = NULL;
	for (int i = 0; keys[i]; i++) {
		size_t n = strlen(keys[i]);
		if (strncmp(keys[i], p, n)) continue;
		if (p[n] == '=') *val = p + n + 1;
		else if (p[n]) continue;
		return i;
	}
	*val = p;
	return -1;
}

char *realpath(const char *restrict path, char *restrict out) {
	enum { MAX = 4096 };
	char *rest = malloc(MAX * 2), *res = malloc(MAX), *link = malloc(MAX);
	int links = 0;
	char *ok = NULL;
	if (!rest || !res || !link) goto end;
	if (!*path) { errno = ENOENT; goto end; }
	if (strlen(path) >= MAX) { errno = ENAMETOOLONG; goto end; }
	strcpy(rest, path);
	*res = 0;
	if (*path != '/') {
		if (!getcwd(res, MAX)) goto end;
		if (!res[1]) *res = 0;
	}
	for (char *p = rest; *p;) {
		size_t n = strcspn(p, "/");
		if (!n || (n == 1 && *p == '.')) { p += n; if (*p) p++; continue; }
		if (n == 2 && p[0] == '.' && p[1] == '.') {
			char *s = strrchr(res, '/');
			if (s) *s = 0;
			p += n;
			continue;
		}
		size_t r = strlen(res);
		if (r + n + 2 > MAX) { errno = ENAMETOOLONG; goto end; }
		res[r] = '/';
		memcpy(res + r + 1, p, n);
		res[r + 1 + n] = 0;
		p += n;
		struct stat st;
		if (lstat(res, &st)) goto end;
		if (S_ISLNK(st.st_mode)) {
			ssize_t l = readlink(res, link, MAX - 1);
			if (l < 0) goto end;
			if (++links > 40) { errno = ELOOP; goto end; }
			size_t left = strlen(p);
			if (l + left >= MAX) { errno = ENAMETOOLONG; goto end; }
			memmove(rest + l, p, left + 1);
			memcpy(rest, link, l);
			p = rest;
			res[*link == '/' ? 0 : r] = 0;
		} else if (*p && !S_ISDIR(st.st_mode)) { errno = ENOTDIR; goto end; }
	}
	if (!*res) strcpy(res, "/");
	ok = out ? strcpy(out, res) : strdup(res);
end:
	free(rest);
	free(res);
	free(link);
	return ok;
}
