// cxref [-cs] [-o file] [-w num] [-D name[=def]].. [-I dir].. [-U name].. file..: where each name in C source is used
//   -c   one table for all files        -s   doesn't write the files' names
//   -o   writes to this file            -w   the longest a line can be: 80, if it isn't given or is under 51
//   -D, -I & -U are as for c17
// A line has a name, the file, the function & the lines there. * marks one where it's declared.
// Names of members, tags & labels aren't shown. Macros are, from the source: it's read for them without asking which #if is true.
// What a header from /usr/include has isn't shown, but its names are where the files use them.
#include "../cflow/scan.h"
#include <unistd.h>
#include <locale.h>
#include <errno.h>

char *tool = "cxref";

typedef struct { char *name, *file, *in; int line; bool decl; } Ref;
static Ref *refs;
static int nref, capref;
static void ref(char *name, char *file, char *in, int line, bool decl) {
	if (nref == capref) refs = grow(refs, (capref = capref ? capref * 2 : 1024) * sizeof *refs);
	refs[nref++] = (Ref){ name, file, in ? in : "-", line, decl };
}

// Where functions are, to know which one a macro is used in
typedef struct { char *name, *file; int from, to; } Func;
static Func *funcs;
static int nfunc, capfunc;

static char *root;
static bool system_(char *file) { int n = strlen(root); return !strncmp(file, root, n) && !strncmp(file + n, "/usr/include/", 13); }

void declared(Decl *d) {
	if (system_(d->file)) return;
	ref(d->name, d->file, d->body ? NULL : d->in, d->line, true);
	if (!d->body) return;
	if (nfunc == capfunc) funcs = grow(funcs, (capfunc = capfunc ? capfunc * 2 : 64) * sizeof *funcs);
	funcs[nfunc++] = (Func){ d->name, d->file, d->line, d->line };
}
void used(Decl *d, char *name, char *file, int line, char *in, bool called) {
	if (!system_(file)) ref(name, file, in, line, false);
}
void funcend(char *in, char *file, int line) {
	if (nfunc && !strcmp(funcs[nfunc - 1].name, in)) funcs[nfunc - 1].to = line;
}

// Macros. The files are the one given & all it includes

typedef struct File { struct File *next; char *path, *s; } File;
static File *files;
typedef struct Macro { struct Macro *next; char *name; } Macro;
static Macro *macros[1024];
static char **dirs;
static int ndir;

static Macro **bucket(char *s, int n) {
	unsigned h = 5381;
	for (int i = 0; i < n; i++) h = h * 33 + (unsigned char)s[i];
	return &macros[h & 1023];
}
static Macro *macro(char *s, int n) {
	for (Macro *m = *bucket(s, n); m; m = m->next) if (!strncmp(m->name, s, n) && !m->name[n]) return m;
	return NULL;
}
static void define(char *s, int n) {
	if (macro(s, n)) return;
	Macro *m = grow(NULL, sizeof *m), **b = bucket(s, n);
	*m = (Macro){ *b, fmt("%.*s", n, s) };
	*b = m;
}

static char *load(char *path) {
	FILE *f = fopen(path, "r");
	if (!f) return NULL;
	size_t n = 0, cap = 16384, r;
	char *b = grow(NULL, cap);
	while ((r = fread(b + n, 1, cap - n - 1, f))) {
		n += r;
		if (cap - n < 2) b = grow(b, cap *= 2);
	}
	fclose(f);
	b[n] = 0;
	return b;
}

static bool idc(int c) { return isalnum(c) || c == '_' || c >= 128; }

// The next name in *p that isn't in a comment or string, or NULL at the end. In a line with a # it's still given.
// *hash is the # that started this line, if there's one
static char *nextid(char **p, int *line, char **hash, int *len) {
	char *s = *p;
	bool bol = s[0] && !*line;
	if (bol) *line = 1;
	while (*s) {
		if (*s == '\n') { ++*line; s++; *hash = NULL; bol = true; continue; }
		if (*s == '\\' && s[1] == '\n') { ++*line; s += 2; continue; }
		if (*s == ' ' || *s == '\t' || *s == '\r') { s++; continue; }
		if (s[0] == '/' && s[1] == '/') { while (*s && *s != '\n') { if (*s == '\\' && s[1] == '\n') { ++*line; s++; } s++; } continue; }
		if (s[0] == '/' && s[1] == '*') {
			for (s += 2; *s && !(s[0] == '*' && s[1] == '/'); s++) if (*s == '\n') ++*line;
			if (*s) s += 2;
			continue;
		}
		if (*s == '#' && bol) *hash = s;
		bol = false;
		if (*s == '"' || *s == '\'') {
			char q = *s++;
			while (*s && *s != q && *s != '\n') {
				if (*s == '\\' && s[1]) { if (s[1] == '\n') ++*line; s++; }
				s++;
			}
			if (*s == q) s++;
			continue;
		}
		if (idc((unsigned char)*s)) {
			char *e = s;
			while (idc((unsigned char)*e)) e++;
			*p = e;
			*len = e - s;
			if (isdigit((unsigned char)*s)) { s = e; continue; }
			return s;
		}
		s++;
	}
	*p = s;
	return NULL;
}
static bool is(char *s, int n, const char *w) { return strlen(w) == n && !strncmp(s, w, n); }

// Reads path & what it includes, for the macros they define
static bool collect(char *path) {
	for (File *f = files; f; f = f->next) if (!strcmp(f->path, path)) return true;
	char *s = load(path);
	if (!s) return false;
	File *f = grow(NULL, sizeof *f);
	*f = (File){ files, path, s };
	files = f;
	char *p = s, *hash = NULL, *w, *was = NULL;
	int line = 0, n;
	while ((w = nextid(&p, &line, &hash, &n))) {
		if (!hash || hash == was) continue;
		was = hash;
		if (is(w, n, "define")) {
			w = nextid(&p, &line, &hash, &n);
			if (w && hash) define(w, n);
			if (!w) break;
		} else if (is(w, n, "include")) {
			char *q = p + strspn(p, " \t"), end = *q == '<' ? '>' : *q;
			if (end != '"' && end != '>') continue;
			q++;
			char *e = q;
			while (*e && *e != end && *e != '\n') e++;
			char *name = fmt("%.*s", (int)(e - q), q), *sl = strrchr(path, '/');
			if (*name == '/') { collect(name); continue; }
			if (end == '"' && collect(sl ? fmt("%.*s%s", (int)(sl - path) + 1, path, name) : name)) continue;
			for (int i = 0; i < ndir; i++) if (collect(fmt("%s/%s", dirs[i], name))) break;
		}
	}
	return true;
}

// Notes where the macros are used in the files that aren't the system's
static void usemacros(void) {
	for (File *f = files; f; f = f->next) {
		if (system_(f->path)) continue;
		char *p = f->s, *hash = NULL, *w, *was = NULL;
		int line = 0, n;
		bool def = false;
		while ((w = nextid(&p, &line, &hash, &n))) {
			if (hash && hash != was) {
				// the directive's own name
				was = hash;
				def = is(w, n, "define");
				if (is(w, n, "include")) p += strcspn(p, "\n");
				continue;
			}
			Macro *m = macro(w, n);
			if (m) {
				char *in = NULL;
				if (!hash) for (int i = 0; i < nfunc; i++)
					if (funcs[i].from <= line && line <= funcs[i].to && !strcmp(funcs[i].file, f->path)) in = funcs[i].name;
				ref(m->name, f->path, in, line, def);
			}
			def = false;
		}
	}
}

static int byname(const void *a, const void *b) {
	const Ref *x = a, *y = b;
	int c = strcoll(x->name, y->name);
	if (!c) c = strcmp(x->name, y->name);
	if (!c) c = strcmp(x->file, y->file);
	if (!c) c = strcmp(x->in, y->in);
	if (!c) c = x->line - y->line;
	return c ? c : y->decl - x->decl;
}

static int width = 80;

static void table(void) {
	qsort(refs, nref, sizeof *refs, byname);
	int wn = 6, wf = 4, wi = 8;
	for (int i = 0; i < nref; i++) {
		int n = strlen(refs[i].name), f = strlen(refs[i].file), g = strlen(refs[i].in);
		if (n > wn) wn = n;
		if (f > wf) wf = f;
		if (g > wi) wi = g;
	}
	// long names go past their column, so that lines have room for numbers
	int most = (width - 12) / 3;
	if (wn > most) wn = most;
	if (wf > most) wf = most;
	if (wi > most) wi = most;
	int left = wn + wf + wi + 3;
	printf("%-*s %-*s %-*s LINE\n", wn, "SYMBOL", wf, "FILE", wi, "FUNCTION");
	for (int i = 0; i < nref; ) {
		Ref *r = &refs[i];
		int at = printf("%-*s %-*s %-*s", wn, r->name, wf, r->file, wi, r->in);
		// one too long for the width has its numbers on the next line
		if (at + 7 > width && at >= left) { printf("\n%*s", left - 1, ""); at = left - 1; }
		int line = 0;
		for (; i < nref && !strcmp(refs[i].name, r->name) && !strcmp(refs[i].file, r->file) && !strcmp(refs[i].in, r->in); i++) {
			if (refs[i].line == line) continue;
			line = refs[i].line;
			char *s = fmt(" %s%d", refs[i].decl ? "*" : "", line);
			if (at + (int)strlen(s) > width) { printf("\n%*s", left - 1, ""); at = left - 1; }
			at += printf("%s", s);
			free(s);
		}
		putchar('\n');
	}
	nref = 0;
}

int main(int argc, char **argv) {
	setlocale(LC_ALL, "");
	char *opts = "", *out = NULL;
	bool all = false, silent = false;
	int c;
	root = getenv("C17ROOT");
	if (!root) root = "";
	dirs = grow(NULL, (argc + 1) * sizeof *dirs);
	while ((c = getopt(argc, argv, "cso:w:D:I:U:")) != -1) switch (c) {
	case 'c': all = true; break;
	case 's': silent = true; break;
	case 'o': out = optarg; break;
	case 'w': width = atoi(optarg); if (width < 51) width = 80; break;
	case 'I': dirs[ndir++] = optarg; // & on
	case 'D': case 'U': opts = fmt("%s -%c %s", opts, c, quote(optarg)); break;
	default: goto usage;
	}
	if (optind == argc) {
	usage:
		fprintf(stderr, "usage: cxref [-cs] [-o file] [-w num] [-D name[=def]].. [-I dir].. [-U name].. file..\n");
		return 2;
	}
	dirs[ndir++] = fmt("%s/usr/include", root);
	// -o may name a file that's read
	FILE *to = NULL;
	if (out && !(to = tmpfile())) fail(out, strerror(errno));
	int keep = to ? dup(1) : -1;
	if (to) { fflush(stdout); dup2(fileno(to), 1); }
	bool first = true;
	for (; optind < argc; optind++) {
		char *path = argv[optind];
		if (!ends(path, ".c")) fail(path, "its name doesn't end in .c");
		nfunc = 0;
		files = NULL;
		memset(macros, 0, sizeof macros);
		preprocess(opts, path);
		collect(path);
		usemacros();
		if (all) continue;
		if (!first) putchar('\n');
		first = false;
		if (!silent) printf("%s\n\n", path);
		table();
	}
	if (all) table();
	if (fflush(stdout) || ferror(stdout)) fail("write error", NULL);
	if (to) {
		dup2(keep, 1);
		FILE *f = fopen(out, "w");
		if (!f) fail(out, strerror(errno));
		rewind(to);
		while ((c = getc(to)) != EOF) putc(c, f);
		if (fclose(f)) fail(out, "write error");
	}
	return 0;
}
