// cflow [-r] [-d num] [-D name[=def]].. [-i x|_].. [-I dir].. [-U name].. file..: which function calls which
//   -d   goes no deeper than this
//   -i   x: data too. _: names that start with _ too
//   -r   who calls each function, sorted by its name
//   -D, -I & -U go to c17, which reads .c files. .y & .l go through yacc & lex first, & .i is what c17 -E gave.
// Any other file is an object, a program or an archive's member taken out of it. There a name's place is its value there.
// Each caller has a line for a function the first time it calls it, & then those for its data.
// Functions that nothing here calls start a graph, then those left, which only call each other.
#include "scan.h"
#include <unistd.h>
#include <locale.h>
#include <errno.h>

char *tool = "cflow";

typedef struct Node Node;
typedef struct { Node **v; int n, cap; } List;
struct Node {
	Node *next;
	char *name, *type, *file;
	char *of;                // for a static, the file that has it
	char *place;             // where it's defined, or NULL
	bool data, called;
	int shown;               // the line it was written on
	List to, from;
};
static Node *nodes, **last = &nodes;
static bool usedata, useunder, reverse;
static int maxdepth = 0x7fffffff, nline;
// the file being read
static char *cur;
// where yacc's & lex's output is
static char *tmp = "";
static bool hastmp;

static void cleanup(void) {
	if (!hastmp) return;
	unlink(fmt("%s/y.tab.c", tmp));
	unlink(fmt("%s/lex.yy.c", tmp));
	rmdir(tmp);
}

static void put(List *l, Node *n) {
	for (int i = 0; i < l->n; i++) if (l->v[i] == n) return;
	if (l->n == l->cap) l->v = grow(l->v, (l->cap = l->cap ? l->cap * 2 : 8) * sizeof *l->v);
	l->v[l->n++] = n;
}

// The node of a name: the file's static, or the one for all files
static Node *node(char *name, char *of) {
	for (Node *n = nodes; n; n = n->next)
		if (!strcmp(n->name, name) && (of ? n->of && !strcmp(n->of, of) : !n->of)) return n;
	Node *n = grow(NULL, sizeof *n);
	*n = (Node){ .name = fmt("%s", name), .of = of };
	*last = n;
	last = &n->next;
	return n;
}
static Node *find(char *name) {
	for (Node *n = nodes; n; n = n->next) if (n->of && !strcmp(n->of, cur) && !strcmp(n->name, name)) return n;
	return node(name, NULL);
}

// What's in the temporary directory is shown by its name there
static char *shown(char *file) {
	int n = strlen(tmp);
	return hastmp && !strncmp(file, tmp, n) && file[n] == '/' ? file + n + 1 : file;
}

void declared(Decl *d) {
	if ((d->kind != FUNC && d->kind != DATA) || d->store == AUTO) return;
	bool def = d->kind == FUNC ? d->body : d->store != EXTERN;
	if (!def && d->store != STATIC) return;
	Node *n = node(d->name, d->store == STATIC ? cur : NULL);
	n->data = d->kind == DATA;
	if (!def || n->place) return;
	n->type = d->type;
	n->place = fmt("<%s %d>", shown(d->file), d->line);
}
void used(Decl *d, char *name, char *file, int line, char *caller, bool called) {
	if (!caller || (d && (d->kind == TYPE || d->kind == CONST || d->store == AUTO))) return;
	if (!d && !called) return;
	Node *n = find(name);
	if (d ? d->kind == DATA : !called) n->data = true;
	Node *c = find(caller);
	put(&c->to, n);
	put(&n->from, c);
	if (c != n) n->called = true;
}
void funcend(char *f, char *file, int line) {}

// Objects

static unsigned char *op, *oend;
static bool obad;
static int byte(void) {
	if (op >= oend) { obad = true; return 0; }
	return *op++;
}
static unsigned num(void) {
	unsigned v = 0;
	for (int s = 0, c = 128; c & 128; s += 7) { c = byte(); if (s < 32) v |= (unsigned)(c & 127) << s; }
	return v;
}
static void past(unsigned n) { if (n > oend - op) { obad = true; n = oend - op; } op += n; }
static char *text(void) {
	unsigned n = num();
	unsigned char *p = op;
	past(n);
	return fmt("%.*s", (int)(op - p), p);
}
typedef struct { char **v; int n; bool *imported; } Names;
static Names of[2];           // functions & globals by their index
static void more(Names *l, int n) {
	// each takes a byte or more, but 1 more is for an import, which has been read
	if (n < 0 || (n > 1 && n > oend - op)) { obad = true; return; }
	l->v = grow(l->v, (l->n + n + 1) * sizeof *l->v);
	l->imported = grow(l->imported, (l->n + n + 1) * sizeof *l->imported);
	for (int i = 0; i < n; i++) { l->v[l->n + i] = NULL; l->imported[l->n + i] = false; }
	l->n += n;
}
static void named(int kind, unsigned i, char *name, bool global) {
	Names *l = &of[kind];
	if (i >= l->n || l->v[i]) return;
	l->v[i] = name;
	if (l->imported[i]) return;
	Node *n = node(name, global ? NULL : cur);
	n->data = kind;
	if (!n->place) { n->type = ""; n->place = fmt("<%s %s %u>", cur, kind ? "data" : "text", i); }
}

static void limits(void) { int f = num(); num(); if (f & 1) num(); }
static void valtype(void) { int c = byte(); if (c == 0x63 || c == 0x64) num(); }

// One instruction. Gives what it calls or reads the address of: a function 1 + index, a global -1 - index, or 0
static int instr(int *nest) {
	int c = byte(), n;
	if (c == 0x02 || c == 0x03 || c == 0x04 || c == 0x06 || c == 0x1f) {
		++*nest;
		num();
		if (c == 0x1f) for (n = num(); n > 0 && !obad; n--) { int k = num(); if (k < 2) num(); num(); }
		return 0;
	}
	if (c == 0x0b) { --*nest; return 0; }
	if (c == 0x10 || c == 0x12 || c == 0xd2) return 1 + (int)num();
	if (c == 0x23 || c == 0x24) return -1 - (int)num();
	if (c == 0x0e) { for (n = num(); n >= 0 && !obad; n--) num(); return 0; }
	if (c == 0x11 || c == 0x13) { num(); num(); return 0; }
	if (c == 0x1c) { for (n = num(); n > 0 && !obad; n--) valtype(); return 0; }
	if (c >= 0x28 && c <= 0x3e) { int a = num(); if (a & 64) num(); num(); return 0; }
	if (c == 0x43) { past(4); return 0; }
	if (c == 0x44) { past(8); return 0; }
	if ((c >= 0x07 && c <= 0x09) || c == 0x0c || c == 0x0d || (c >= 0x14 && c <= 0x15) || (c >= 0x18 && c <= 0x18)
		|| (c >= 0x20 && c <= 0x26) || (c >= 0x3f && c <= 0x42) || c == 0xd0 || c == 0xd5 || c == 0xd6) { num(); return 0; }
	if (c == 0xfc) {
		n = num();
		if (n == 8 || n == 10 || n == 12 || n == 14) { num(); num(); }
		else if (n > 8 && n < 18) num();
		return 0;
	}
	if (c == 0xfe) { if (num() == 3) byte(); else { num(); num(); } return 0; }
	// the vector & garbage collector ones aren't in what c17 makes
	if (c == 0xfb || c == 0xfd) obad = true;
	return 0;
}

static void object(char *path, unsigned char *d, long len) {
	if (len < 8 || memcmp(d, "\0asm\1\0\0\0", 8)) fail(path, "not C, & not an object");
	obad = false;
	memset(of, 0, sizeof of);
	int nimp = 0;
	// names come after the code, so the code is read in the 2nd round
	for (int round = 0; round < 2; round++) {
		unsigned char *p = d + 8;
		while (p < d + len && !obad) {
			op = p;
			oend = d + len;
			int id = byte(), n = num(), i;
			if (n < 0 || n > oend - op) { obad = true; break; }
			oend = p = op + n;
			if (round) {
				if (id != 10) continue;
				n = num();
				for (i = nimp; n-- > 0 && !obad; i++) {
					unsigned size = num();
					unsigned char *end = op + size, *all = oend;
					if (size > oend - op) { obad = true; break; }
					oend = end;
					for (int k = num(); k > 0 && !obad; k--) { num(); valtype(); }
					int nest = 1;
					while (nest > 0 && op < end && !obad) {
						int r = instr(&nest), kind = r < 0;
						if (!r) continue;
						r = kind ? -r - 1 : r - 1;
						if (r >= of[kind].n || !of[kind].v[r] || i >= of[0].n || !of[0].v[i]) continue;
						Node *a = find(of[0].v[i]), *b = find(of[kind].v[r]);
						b->data = kind;
						put(&a->to, b);
						put(&b->from, a);
						if (a != b) b->called = true;
					}
					op = end;
					oend = all;
				}
			} else if (id == 2) {
				for (n = num(); n > 0 && !obad; n--) {
					text();
					char *name = text();
					int k = byte();
					if (k == 0 || k == 3) {
						if (k == 0) { num(); nimp++; } else { valtype(); byte(); }
						k = k == 3;
						more(&of[k], 1);
						if (obad) break;
						of[k].imported[of[k].n - 1] = true;
						// the linker's own aren't anybody's data
						if (!k || strncmp(name, "__", 2)) named(k, of[k].n - 1, name, true);
					} else if (k == 1) { valtype(); limits(); }
					else if (k == 2) limits();
					else { byte(); num(); }
				}
			} else if (id == 3) more(&of[0], num());
			else if (id == 6) more(&of[1], num());
			else if (id == 7) {
				for (n = num(); n > 0 && !obad; n--) {
					char *name = text();
					int k = byte();
					unsigned x = num();
					if (k == 0 || k == 3) named(k == 3, x, name, true);
				}
			} else if (id == 0 && !strcmp(text(), "name")) {
				while (op < oend && !obad) {
					int k = byte(), size = num();
					unsigned char *end = op + size;
					if (size < 0 || size > oend - op) { obad = true; break; }
					if (k == 1 || k == 7) for (n = num(); n > 0 && !obad; n--) { unsigned x = num(); named(k == 7, x, text(), false); }
					op = end;
				}
			}
		}
	}
	if (obad) fail(path, "this file is damaged, or has instructions that c17 doesn't make");
}

static void readobject(char *path) {
	FILE *f = fopen(path, "rb");
	if (!f) fail(path, strerror(errno));
	long n = 0, cap = 65536, r;
	unsigned char *b = grow(NULL, cap);
	while ((r = fread(b + n, 1, cap - n, f)) > 0) if ((n += r) == cap) b = grow(b, cap *= 2);
	fclose(f);
	object(path, b, n);
}

// The graph

static bool wanted(Node *n) { return (usedata || !n->data) && (useunder || n->name[0] != '_'); }

// Whether n's place & type are shown. Later lines for it have this one's number
static void line(Node *n, int depth) {
	printf("%d%*s%s: ", ++nline, depth * 4 + 1, "", n->name);
	if (n->shown) { printf("%d\n", n->shown); return; }
	if (!n->place) { puts("<>"); return; }
	n->shown = nline;
	printf("%s%s%s\n", n->type, *n->type ? ", " : "", n->place);
}

static void graph(Node *n, int depth) {
	bool seen = n->shown;
	line(n, depth);
	if (seen || depth + 1 >= maxdepth) return;
	n->shown = nline;
	for (int data = 0; data < 2; data++)
		for (int i = 0; i < n->to.n; i++)
			if (n->to.v[i]->data == data && wanted(n->to.v[i])) graph(n->to.v[i], depth + 1);
}

static int byname(const void *a, const void *b) {
	Node *x = *(Node **)a, *y = *(Node **)b;
	int c = strcoll(x->name, y->name);
	if (!c) c = strcmp(x->name, y->name);
	return c ? c : strcmp(x->of ? x->of : "", y->of ? y->of : "");
}

int main(int argc, char **argv) {
	setlocale(LC_ALL, "");
	char *opts = "";
	int c;
	while ((c = getopt(argc, argv, "rd:D:i:I:U:")) != -1) switch (c) {
	case 'r': reverse = true; break;
	case 'd': c = atoi(optarg); if (c > 0) maxdepth = c; break;
	case 'i':
		if (!strcmp(optarg, "x")) usedata = true;
		else if (!strcmp(optarg, "_")) useunder = true;
		else goto usage;
		break;
	case 'D': case 'I': case 'U': opts = fmt("%s -%c %s", opts, c, quote(optarg)); break;
	default: goto usage;
	}
	if (optind == argc) {
	usage:
		fprintf(stderr, "usage: cflow [-r] [-d num] [-D name[=def]].. [-i x|_].. [-I dir].. [-U name].. file..\n");
		return 2;
	}
	atexit(cleanup);
	for (; optind < argc; optind++) {
		cur = argv[optind];
		if (ends(cur, ".c")) preprocess(opts, cur);
		else if (ends(cur, ".i")) {
			FILE *f = fopen(cur, "r");
			if (!f) fail(cur, strerror(errno));
			scan(f, cur);
			fclose(f);
		} else if (ends(cur, ".y") || ends(cur, ".l")) {
			bool y = ends(cur, ".y");
			if (!hastmp) {
				char *d = getenv("TMPDIR");
				tmp = fmt("%s/cflowXXXXXX", d && *d ? d : "/tmp");
				if (!mkdtemp(tmp)) fail(tmp, strerror(errno));
			}
			hastmp = true;
			char *made = fmt("%s/%s", tmp, y ? "y.tab.c" : "lex.yy.c");
			char *sl = strrchr(cur, '/');
			// includes are looked for where the file is
			char *dir = sl ? fmt("%.*s", (int)(sl - cur) + 1, cur) : ".";
			fflush(stdout);
			if (system(y ? fmt("yacc -b %s/y %s", quote(tmp), quote(cur)) : fmt("lex -t %s >%s", quote(cur), quote(made)))) return 1;
			preprocess(fmt("%s -I %s", opts, quote(dir)), made);
		} else if (ends(cur, ".s")) fail(cur, "there's no assembler for this");
		else readobject(cur);
	}
	int n = 0;
	for (Node *p = nodes; p; p = p->next) n++;
	Node **v = grow(NULL, (n + 1) * sizeof *v);
	n = 0;
	for (Node *p = nodes; p; p = p->next) if (wanted(p)) v[n++] = p;
	if (reverse) {
		qsort(v, n, sizeof *v, byname);
		for (int i = 0; i < n; i++) {
			List *l = &v[i]->from;
			if (!l->n) continue;
			line(v[i], 0);
			if (maxdepth > 1) for (int j = 0; j < l->n; j++) if (wanted(l->v[j])) line(l->v[j], 1);
		}
	} else {
		for (int i = 0; i < n; i++) if (v[i]->place && !v[i]->data && !v[i]->called) graph(v[i], 0);
		if (maxdepth > 1) for (int i = 0; i < n; i++) if (v[i]->place && !v[i]->data && !v[i]->shown) graph(v[i], 0);
	}
	if (fflush(stdout) || ferror(stdout)) fail("write error", NULL);
	return 0;
}
