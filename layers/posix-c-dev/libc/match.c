// Shell patterns & words: fnmatch, glob & wordexp
#include "wax.h"
#include <fnmatch.h>
#include <glob.h>
#include <wordexp.h>
#include <stdlib.h>
#include <string.h>
#include <wctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <spawn.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>

// The next character. A byte that isn't valid is one of its own, past all others
static int next(const char **s) {
	wchar_t w;
	int n;
	if (**s >= 0) return *(*s)++;
	n = mbtowc(&w, *s, 4);
	if (n < 1) return 0x110000 + (unsigned char)*(*s)++;
	*s += n;
	return w;
}
static int same(int a, int b, int fl) { return a == b || (fl & FNM_CASEFOLD && towlower(a) == towlower(b)); }

// One end of a range in [], or a character alone. -1 if it isn't valid
static int elem(const char **p, int fl) {
	const char *q = *p;
	if (*q == '[' && (q[1] == '.' || q[1] == '=')) {
		int k = q[1], c;
		q += 2;
		c = next(&q);
		// only one character can be a collating element here
		if (!c || *q != k || q[1] != ']') return -1;
		*p = q + 2;
		return c;
	}
	if (*q == '\\' && !(fl & FNM_NOESCAPE) && q[1]) ++*p;
	return next(p);
}
// Whether c is in the [] at *p, which goes past it. -1 if that isn't one, so its [ is just a [
static int bracket(const char **pp, int c, int fl) {
	const char *p = *pp + 1;
	int not = *p == '!' || *p == '^', in = 0;
	if (not) p++;
	for (int first = 1; first || *p != ']'; first = 0) {
		if (!*p || (*p == '/' && fl & FNM_PATHNAME)) return -1;
		if (*p == '[' && p[1] == ':') {
			char name[16];
			size_t n = strcspn(p + 2, ":");
			if (n < sizeof name && p[n + 3] == ']') {
				memcpy(name, p + 2, n);
				name[n] = 0;
				wctype_t t = wctype(name);
				if (iswctype(c, t) || (fl & FNM_CASEFOLD && (iswctype(towlower(c), t) || iswctype(towupper(c), t)))) in = 1;
				p += n + 4;
				continue;
			}
		}
		int a = elem(&p, fl), b = a;
		if (*p == '-' && p[1] && p[1] != ']') {
			p++;
			b = elem(&p, fl);
		}
		if (a < 0 || b < 0 || (fl & FNM_PATHNAME && (a == '/' || b == '/'))) return -1;
		if (a <= c && c <= b) in = 1;
		if (fl & FNM_CASEFOLD) {
			int l = towlower(c), u = towupper(c);
			if ((a <= l && l <= b) || (a <= u && u <= b)) in = 1;
		}
	}
	*pp = p + 1;
	return in != not;
}
int fnmatch(const char *p, const char *s, int fl) {
	// where to go on from when the last * takes one more
	const char *p0 = NULL, *s0 = NULL, *start = s;
	for (;;) {
		// a . that only a . in the pattern matches
		int dot = fl & FNM_PERIOD && *s == '.' && (s == start || (fl & FNM_PATHNAME && s[-1] == '/'));
		if (*p == '*') {
			if (dot) return FNM_NOMATCH;
			p0 = ++p;
			s0 = s;
			continue;
		}
		if (!*s) return *p ? FNM_NOMATCH : 0;
		if (*p) {
			const char *t = s;
			int c = next(&t), slash = c == '/' && fl & FNM_PATHNAME, m = -1;
			if (*p == '?') {
				p++;
				m = !dot && !slash;
			} else if (*p == '[') {
				m = bracket(&p, c, fl);
				if (m > 0) m = !dot && !slash;
			}
			if (m < 0) {
				if (*p == '\\' && !(fl & FNM_NOESCAPE)) p++;
				m = same(next(&p), c, fl);
			}
			if (m) {
				s = t;
				// no * goes past a /
				if (slash) p0 = NULL;
				continue;
			}
		}
		if (!p0 || (*s0 == '/' && fl & FNM_PATHNAME)) return FNM_NOMATCH;
		next(&s0);
		s = s0;
		p = p0;
	}
}

typedef struct { char **v; int n, cap; } List;

// Adds s, from malloc, or frees it when there's no room
static int add(List *l, char *s) {
	if (!s) return 0;
	if (l->n == l->cap) {
		int c = l->cap ? l->cap * 2 : 16;
		char **v = realloc(l->v, c * sizeof *v);
		if (!v) { free(s); return 0; }
		l->v = v;
		l->cap = c;
	}
	l->v[l->n++] = s;
	return 1;
}
// Moves l to the end of the n words at *v, which come after some NULLs
static int join(List *l, char ***v, size_t *n, size_t offs) {
	char **t = realloc(*v, (offs + *n + l->n + 1) * sizeof *t);
	if (t) {
		if (!*v) memset(t, 0, offs * sizeof *t);
		if (l->n) memcpy(t + offs + *n, l->v, l->n * sizeof *t);
		*n += l->n;
		t[offs + *n] = NULL;
		*v = t;
	} else while (l->n) free(l->v[--l->n]);
	free(l->v);
	return t != NULL;
}

typedef struct { List l; int flags; int (*err)(const char *, int); char path[4096]; } Glob;

// Whether to stop for a dir that can't be read
static int stop(Glob *g) {
	int e = errno;
	if (e == ENOENT || e == ENOTDIR) return 0;
	return (g->err && g->err(g->path, e)) || g->flags & GLOB_ERR ? GLOB_ABORTED : 0;
}
// Adds what matches pattern p in the dir whose name is the n bytes in path. Changes p, but puts it back
static int walk(Glob *g, size_t n, char *p) {
	int esc = !(g->flags & GLOB_NOESCAPE), magic = 0;
	struct stat st;
	char *e;
	// names with nothing to match go to path as they are
	for (;;) {
		while (*p == '/') {
			if (n + 2 > sizeof g->path) return 0;
			g->path[n++] = *p++;
		}
		g->path[n] = 0;
		if (!*p) {
			// a / at the end wants a dir
			int dir = n && g->path[n - 1] == '/';
			if (dir ? stat(g->path, &st) || !S_ISDIR(st.st_mode) : lstat(g->path, &st)) return 0;
			if (g->flags & GLOB_MARK && !dir && !stat(g->path, &st) && S_ISDIR(st.st_mode) && n + 1 < sizeof g->path) {
				g->path[n++] = '/';
				g->path[n] = 0;
			}
			return add(&g->l, strdup(g->path)) ? 0 : GLOB_NOSPACE;
		}
		for (e = p; *e && *e != '/'; e++) {
			if (*e == '*' || *e == '?' || *e == '[') magic = 1;
			else if (*e == '\\' && esc) {
				if (e[1] == '/') break;
				if (e[1]) e++;
			}
		}
		if (magic) break;
		for (; p < e; p++) {
			if (*p == '\\' && esc && p + 1 < e) p++;
			if (n + 2 > sizeof g->path) return 0;
			g->path[n++] = *p;
		}
		if (*p == '\\' && p[1] == '/') p++;
	}
	DIR *d = opendir(n ? g->path : ".");
	if (!d) return stop(g);
	char was = *e, *rest = was == '\\' ? e + 1 : e;
	int r = 0;
	while (!r) {
		errno = 0;
		struct dirent *f = readdir(d);
		if (!f) {
			g->path[n] = 0;
			if (errno) r = stop(g);
			break;
		}
		// WASI's types: 3 is a dir, 7 a symlink, & 0 isn't known
		if (was && f->d_type != 3 && f->d_type != 7 && f->d_type) continue;
		*e = 0;
		int no = fnmatch(p, f->d_name, FNM_PERIOD | (esc ? 0 : FNM_NOESCAPE));
		*e = was;
		size_t k = strlen(f->d_name);
		if (no || n + k + 2 > sizeof g->path) continue;
		memcpy(g->path + n, f->d_name, k + 1);
		r = walk(g, n + k, rest);
	}
	closedir(d);
	return r;
}
static int order(const void *a, const void *b) { return strcoll(*(char *const *)a, *(char *const *)b); }

int glob(const char *restrict p, int fl, int (*err)(const char *, int), glob_t *restrict o) {
	if (!(fl & GLOB_DOOFFS)) o->gl_offs = 0;
	if (!(fl & GLOB_APPEND)) { o->gl_pathc = 0; o->gl_pathv = NULL; }
	Glob *g = malloc(sizeof *g);
	char *t = strdup(p);
	int r = GLOB_NOSPACE;
	if (g && t) {
		g->l = (List){0};
		g->flags = fl;
		g->err = err;
		r = *t ? walk(g, 0, t) : 0;
		if (!r && !g->l.n) {
			if (!(fl & GLOB_NOCHECK)) r = GLOB_NOMATCH;
			else if (!add(&g->l, strdup(p))) r = GLOB_NOSPACE;
		}
		if (!(fl & GLOB_NOSORT) && g->l.n) qsort(g->l.v, g->l.n, sizeof *g->l.v, order);
		// what was found before an error is given too
		if (r != GLOB_NOMATCH && !join(&g->l, &o->gl_pathv, &o->gl_pathc, o->gl_offs)) r = GLOB_NOSPACE;
	}
	free(t);
	free(g);
	return r;
}
static void drop(char **v, size_t n, size_t offs) {
	if (v) for (size_t i = 0; i < n; i++) free(v[offs + i]);
	free(v);
}
void globfree(glob_t *g) {
	drop(g->gl_pathv, g->gl_pathc, g->gl_offs);
	g->gl_pathv = NULL;
	g->gl_pathc = 0;
}

// wordexp has sh do the work, so first come the checks that sh doesn't make.
// Goes past what ends with end, which is 0 for all of it. quoted: it's in "". nocmd: the text may have a command in
// it, & none may run, so what sh might read in another way than here counts as one
static int scan(const char **pp, int end, int quoted, int nocmd) {
	const char *p = *pp;
	int r = 0, start = 1, c;
	while (!r) {
		// a comment goes to the end
		if (!end && start && *p == '#') break;
		c = *p++;
		start = c == ' ' || c == '\t';
		if (c == end) { if (!c) p--; break; }
		if (!c) return WRDE_SYNTAX;
		if (nocmd && (end == '}' || end == ')') && (c == '\\' || c == '\'' || c == '"')) return WRDE_CMDSUB;
		if (c == '\\') {
			if (!*p) return WRDE_SYNTAX;
			if (*p == '\n' && end != ')') return WRDE_BADCHAR;
			p++;
		} else if (c == '\'' && !quoted) {
			p = strchr(p, '\'');
			if (!p++) return WRDE_SYNTAX;
		} else if (c == '"') r = scan(&p, '"', 1, nocmd);
		else if (c == '`') {
			if (nocmd) return WRDE_CMDSUB;
			for (; *p != '`'; p++)
				if (!*p || (*p == '\\' && !*++p)) return WRDE_SYNTAX;
			p++;
		} else if (c == '$' && *p == '\'' && !quoted) {
			for (p++; *p != '\''; p++)
				if (!*p || (*p == '\\' && !*++p)) return WRDE_SYNTAX;
			p++;
		} else if (c == '$' && *p == '{') {
			p++;
			r = scan(&p, '}', quoted, nocmd);
		} else if (c == '$' && *p == '(') {
			int sum = p[1] == '(';
			if (nocmd && !sum) return WRDE_CMDSUB;
			p += 1 + sum;
			r = scan(&p, ')', 0, nocmd);
			if (sum && !r) {
				// $((a) b) is a command
				if (*p == ')') p++;
				else if (nocmd) return WRDE_CMDSUB;
				else r = scan(&p, ')', 0, nocmd);
			}
		} else if (c == '(' && end == ')') r = scan(&p, ')', 0, nocmd);
		else if (!end && strchr("\n|&;<>(){}", c)) return WRDE_BADCHAR;
	}
	*pp = p;
	return r;
}

// $1 has the words. With $2, unset variables are errors, & a line first says the words could be read
static const char script[] =
	"eval \"if false; then set -- $1\nfi\" || exit\n"
	"case $# in 2) echo; set -u ;; esac\n"
	"eval \"shift $#; set -- $1\" || exit\n"
	"case $# in 0) ;; *) printf '%s\\0' \"$@\" ;; esac";
extern char **environ;

int wordexp(const char *restrict s, wordexp_t *restrict o, int fl) {
	if (fl & WRDE_REUSE) wordfree(o);
	const char *e = s;
	int r = scan(&e, 0, 0, fl & WRDE_NOCMD && (strstr(s, "$(") || strchr(s, '`')));
	if (r) return r;
	char *words = strndup(s, e - s), *b = NULL;
	if (!words) return WRDE_NOSPACE;
	int p[2];
	if (pipe(p)) { free(words); return WRDE_NOSPACE; }
	posix_spawn_file_actions_t a;
	posix_spawn_file_actions_init(&a);
	posix_spawn_file_actions_adddup2(&a, p[1], 1);
	if (p[0] != 1) posix_spawn_file_actions_addclose(&a, p[0]);
	if (p[1] != 1) posix_spawn_file_actions_addclose(&a, p[1]);
	if (!(fl & WRDE_SHOWERR)) posix_spawn_file_actions_addopen(&a, 2, "/dev/null", O_WRONLY, 0);
	char *argv[] = { "sh", "-c", (char *)script, "sh", words, fl & WRDE_UNDEF ? "u" : NULL, NULL };
	pid_t pid;
	int err = posix_spawnp(&pid, "sh", &a, NULL, argv, environ), st = 0;
	posix_spawn_file_actions_destroy(&a);
	free(words);
	close(p[1]);
	size_t n = 0, cap = 0;
	ssize_t k = 0;
	while (!err) {
		if (n == cap) {
			char *t = realloc(b, cap += 4096);
			if (!t) { err = ENOMEM; break; }
			b = t;
		}
		k = read(p[0], b + n, cap - n);
		if (k <= 0) break;
		n += k;
	}
	close(p[0]);
	if (b && waitpid(pid, &st, 0) < 0) err = ECHILD;
	List l = {0};
	size_t i = 0;
	if (err || k < 0) r = WRDE_NOSPACE;
	else if (fl & WRDE_UNDEF && n) i = 1;
	if (!r && st) r = i ? WRDE_BADVAL : WRDE_SYNTAX;
	while (!r && i < n) {
		char *z = memchr(b + i, 0, n - i);
		if (!z) break;
		if (!add(&l, strdup(b + i))) r = WRDE_NOSPACE;
		i = z - b + 1;
	}
	free(b);
	if (r && r != WRDE_NOSPACE) return r;
	if (!(fl & WRDE_DOOFFS)) o->we_offs = 0;
	if (!(fl & WRDE_APPEND)) { o->we_wordc = 0; o->we_wordv = NULL; }
	return join(&l, &o->we_wordv, &o->we_wordc, o->we_offs) ? r : WRDE_NOSPACE;
}
void wordfree(wordexp_t *o) {
	drop(o->we_wordv, o->we_wordc, o->we_offs);
	o->we_wordv = NULL;
	o->we_wordc = 0;
}
