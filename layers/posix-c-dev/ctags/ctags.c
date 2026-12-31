// ctags [-a] [-f tagsfile] file.., ctags -x file..: where functions, types, structs, unions & enums with a body, & macros
// with arguments are defined, in C source. Writes a line for each, sorted by name, to the file tags, for editors.
//   -a  adds to the tagsfile    -f  writes this file, not tags    -x  writes name, line number, file & the line to stdout
// It reads the source as it is, not as c17 -E gives it, so odd macros can fool it
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <ctype.h>
#include <unistd.h>

typedef struct Tag { char *text, *name; } Tag;
static Tag *tags;
static int ntag, captag;
static bool index_;

static char *path, *src, *p;
// the start of p's line, & its number
static char *bol;
static int line;

static _Noreturn void fail(const char *a, const char *b) {
	fprintf(stderr, "ctags: %s: %s\n", a, b);
	exit(1);
}
static void *grow(void *q, size_t n) {
	if (!(q = realloc(q, n))) fail("out of memory", path ? path : "tags");
	return q;
}
static void add(char *text, char *name) {
	if (ntag == captag) tags = grow(tags, (captag = captag ? captag * 2 : 256) * sizeof *tags);
	tags[ntag++] = (Tag){ text, name };
}

// A name in the source, & its line
typedef struct Id { char *s, *bol; int n, line; } Id;

static void tag(Id d) {
	char *base = strrchr(path, '/'), name[256];
	base = base ? base + 1 : path;
	int n = strlen(base), len = strcspn(d.bol, "\n");
	if (d.n == 4 && !memcmp(d.s, "main", 4)) {
		if (n > 2 && !strcmp(base + n - 2, ".c")) n -= 2;
		snprintf(name, sizeof name, "M%.*s", n, base);
	} else snprintf(name, sizeof name, "%.*s", d.n, d.s);
	size_t room = strlen(name) + strlen(path) + 2 * len + 32;
	char *b = grow(NULL, room), *o = b;
	if (index_) o += snprintf(b, room, "%s %d %s %.*s", name, d.line, path, len, d.bol);
	else {
		o += snprintf(b, room, "%s\t%s\t/^", name, path);
		for (int i = 0; i < len; i++) {
			if (d.bol[i] == '/' || d.bol[i] == '\\') *o++ = '\\';
			*o++ = d.bol[i];
		}
		strcpy(o, "$/");
	}
	add(b, strcpy(grow(NULL, strlen(name) + 1), name));
}

static bool start(int c) { return isalpha(c) || c == '_' || c >= 128; }
static void newline(void) { line++; bol = p; }

// Steps over a string or char, whose quote was just read
static void quoted(int q) {
	while (*p && *p != q && *p != '\n') {
		if (*p == '\\' && p[1] && *++p == '\n') { p++; newline(); }
		else p++;
	}
	if (*p == q) p++;
}
// Steps over blanks & comments, & newlines with nl
static void space(bool nl) {
	for (;;) {
		if (*p == '\n') { if (!nl) return; p++; newline(); }
		else if (*p == '\\' && p[1] == '\n') { p += 2; newline(); }
		else if (isspace((unsigned char)*p)) p++;
		else if (*p == '/' && p[1] == '/') {
			// a \ at its end takes in the next line
			for (; *p && *p != '\n'; p++) if (*p == '\\' && p[1] == '\n') { p++; line++; bol = p + 1; }
		}
		else if (*p == '/' && p[1] == '*') {
			for (p += 2; *p && !(*p == '*' && p[1] == '/');) if (*p++ == '\n') newline();
			if (*p) p += 2;
		} else return;
	}
}
static Id ident(void) {
	Id d = { p, bol, 0, line };
	while (start((unsigned char)*p) || isdigit((unsigned char)*p)) p++;
	d.n = p - d.s;
	return d;
}
static bool is(Id d, const char *s) { return d.n == (int)strlen(s) && !memcmp(d.s, s, d.n); }

// What's known of the declaration being read
typedef struct Decl {
	// nothing read of it yet; a typedef; past an =; past struct, union or enum
	bool any, type, value, body;
	// the last name outside brackets, the first after a (*, a struct's, & the function's
	Id last, ptr, su, fn;
	// a name came after the function's ()
	bool old;
	int paren;
} Decl;

static void file(void) {
	Decl d = {0};
	int depth = 0, nif = 0, prev = 0;
	// the depth & brackets at each #if, which its #else goes back to
	struct { int depth, paren; } ifs[64];
	bool infn = false, lines = true;
	bol = p = src;
	line = 1;
	for (;;) {
		char *was = bol;
		space(true);
		if (bol != was) lines = true;
		int c = (unsigned char)*p;
		if (!c) return;
		if (c == '#' && lines) {
			p++;
			space(false);
			Id w = ident();
			if (is(w, "define")) {
				space(false);
				Id m = ident();
				if (m.n && *p == '(') tag(m);
			} else if (w.n >= 2 && !memcmp(w.s, "if", 2)) {
				if (nif < 64) { ifs[nif].depth = depth; ifs[nif].paren = d.paren; }
				nif++;
			} else if (w.n >= 4 && !memcmp(w.s, "el", 2)) {
				if (nif > 0 && nif <= 64) { depth = ifs[nif - 1].depth; d.paren = ifs[nif - 1].paren; }
			} else if (is(w, "endif") && nif) nif--;
			for (space(false); *p && *p != '\n'; space(false)) {
				if (*p == '"' || *p == '\'') quoted(*p++);
				else p++;
			}
			continue;
		}
		lines = false;
		if (start(c)) {
			Id w = ident();
			if (*p == '"' || *p == '\'') continue;
			if (depth) continue;
			space(true);
			if (is(w, "typedef")) d.type = true;
			else if (is(w, "struct") || is(w, "union") || is(w, "enum")) { d.body = !d.paren; d.su.n = 0; prev = 'a'; continue; }
			else if (is(w, "const") || is(w, "volatile") || is(w, "restrict")) continue;
			else {
				char *q = p;
				if (*q == '(') for (q++; isspace((unsigned char)*q); q++) ;
				bool call = *p == '(' && *q != '*' && !is(w, "_Alignas") && !is(w, "_Atomic") && !is(w, "__attribute__");
				if (d.body && !d.su.n && prev == 'a' && !d.paren) d.su = w;
				else if (!d.paren) { d.body = false; d.last = w; }
				if (!d.ptr.n && prev == '*' && d.paren == 1) d.ptr = w;
				if (d.fn.n && !d.paren) d.old = true;
				// the last, as a macro with no ; may come before
				if (call && !d.value && (!d.fn.n || !d.paren)) d.fn = w;
			}
			prev = 'a';
			d.any = true;
			continue;
		}
		if (isdigit(c)) {
			while (isalnum((unsigned char)*p) || *p == '.' || *p == '_') p++;
			prev = '0';
			continue;
		}
		p++;
		if (c == '"' || c == '\'') { quoted(c); prev = c; continue; }
		if (c == '{') {
			if (!depth++ && !d.paren) {
				if (d.body && d.su.n) tag(d.su);
				infn = !d.body && !d.value && d.fn.n;
				if (infn) tag(d.fn);
				d.body = false;
			}
		} else if (c == '}') {
			if (depth) depth--;
			if (!depth && infn) { d = (Decl){0}; infn = false; }
		} else if (!depth) {
			if (c == '(' || c == '[') d.paren++;
			else if (c == ')' || c == ']') { if (d.paren) d.paren--; }
			else if (c == '=') d.value = true;
			else if ((c == ',' || c == ';') && !d.paren) {
				Id n = d.ptr.n ? d.ptr : d.last;
				if (d.type && n.n) tag(n);
				d.ptr.n = d.last.n = 0;
				// the params of an old function come between its () & {
				if (c == ';' && !(d.fn.n && d.old && !d.type && !d.value)) d = (Decl){0};
			}
		}
		prev = c;
	}
}

static char *readall(const char *name) {
	FILE *f = fopen(name, "rb");
	if (!f) return NULL;
	size_t n = 0, cap = 65536, r;
	char *b = grow(NULL, cap + 1);
	while ((r = fread(b + n, 1, cap - n, f)) > 0) if ((n += r) == cap) b = grow(b, (cap *= 2) + 1);
	if (ferror(f)) fail(name, "can't read it");
	fclose(f);
	b[n] = 0;
	return b;
}

static int order(const void *a, const void *b) {
	const Tag *x = a, *y = b;
	int c = index_ ? strcoll(x->name, y->name) : 0;
	return c ? c : strcmp(x->text, y->text);
}

int main(int argc, char **argv) {
	bool append = false;
	char *out = "tags";
	int c, st = 0;
	while ((c = getopt(argc, argv, "af:x")) != -1) {
		if (c == 'a') append = true;
		else if (c == 'f') out = optarg;
		else if (c == 'x') index_ = true;
		else optind = argc;
	}
	if (optind >= argc) {
		fprintf(stderr, "usage: ctags [-a] [-f tagsfile] file.. | ctags -x file..\n");
		return 2;
	}
	for (int i = optind; i < argc; i++) {
		path = argv[i];
		if (!(src = readall(path))) {
			fprintf(stderr, "ctags: %s: can't read it\n", path);
			st = 1;
			continue;
		}
		file();
		free(src);
	}
	path = NULL;
	char *old = append && !index_ ? readall(out) : NULL;
	for (char *s = old, *e; s && *s; s = e) {
		if ((e = strchr(s, '\n'))) *e++ = 0;
		if (*s) add(s, s);
	}
	if (ntag) qsort(tags, ntag, sizeof *tags, order);
	FILE *f = index_ ? stdout : fopen(out, "wb");
	if (!f) fail(out, "can't write it");
	for (int i = 0; i < ntag; i++)
		if (!i || strcmp(tags[i].text, tags[i - 1].text)) fprintf(f, "%s\n", tags[i].text);
	if (ferror(f) | fclose(f)) fail(out, "can't write it");
	return st;
}
