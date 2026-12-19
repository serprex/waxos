// c17 [-c] [-D name[=value]].. [-E] [-g] [-I dir].. [-L dir].. [-o file] [-O level] [-s] [-U name].. file.. [-l lib]..
// Compiles .c files & links them with .o & .a files to a program, a.out without -o.
// -c stops at .o files, & -E writes the preprocessed source. -g & -O change nothing. -B, -G & -R are for shared
// libraries, which waxos doesn't have.
// Headers are in /usr/include & libraries in /usr/lib, both under $C17ROOT if it's set
#include "c17.h"
#include <stdarg.h>
#include <sys/stat.h>

char **incdirs;
int nincdirs;

// Memory that's kept until the end
void *mk(size_t n) {
	static char *p;
	static size_t left;
	n = (n + 15) & ~(size_t)15;
	if (n > left) {
		size_t c = n > 1 << 20 ? n : 1 << 20;
		p = calloc(1, c);
		if (!p) fail("out of memory");
		left = c;
	}
	left -= n;
	p += n;
	return p - n;
}

char *fmt(const char *f, ...) {
	va_list ap;
	va_start(ap, f);
	int n = vsnprintf(NULL, 0, f, ap);
	va_end(ap);
	char *s = mk(n + 1);
	va_start(ap, f);
	vsnprintf(s, n + 1, f, ap);
	va_end(ap);
	return s;
}

static void room(Buf *b, int n) {
	if (b->n + n <= b->cap) return;
	int c = b->cap ? b->cap : 32;
	while (c < b->n + n) c *= 2;
	b->p = realloc(b->p, c);
	if (!b->p) fail("out of memory");
	b->cap = c;
}
void put1(Buf *b, int c) {
	if (b->n == b->cap) room(b, 1);
	b->p[b->n++] = c;
}
void putn(Buf *b, const void *p, int n) {
	if (!n) return;
	room(b, n);
	memcpy(b->p + b->n, p, n);
	b->n += n;
}
void uleb(Buf *b, u64 v) {
	for (; v > 127; v >>= 7) put1(b, (v & 127) | 128);
	put1(b, v);
}
void sleb(Buf *b, i64 v) {
	for (; v > 63 || v < -64; v >>= 7) put1(b, (v & 127) | 128);
	put1(b, v & 127);
}

static const char *outname;

static void say(Tok *t, const char *kind, const char *f, va_list ap) {
	fflush(stdout);
	if (t && t->file) fprintf(stderr, "%s:%d: %s", t->file, t->line, kind);
	else fprintf(stderr, "c17: ");
	vfprintf(stderr, f, ap);
	putc('\n', stderr);
}
_Noreturn void die(Tok *t, const char *f, ...) {
	va_list ap;
	va_start(ap, f);
	say(t, "error: ", f, ap);
	exit(1);
}
_Noreturn void fail(const char *f, ...) {
	va_list ap;
	va_start(ap, f);
	say(NULL, "", f, ap);
	exit(1);
}
void warn(Tok *t, const char *f, ...) {
	va_list ap;
	va_start(ap, f);
	say(t, "warning: ", f, ap);
	va_end(ap);
}

// The whole file with a 0 after it, or NULL
char *readall(const char *path, int *len) {
	struct stat st;
	if (stat(path, &st) || S_ISDIR(st.st_mode)) return NULL;
	FILE *f = fopen(path, "rb");
	if (!f) return NULL;
	size_t n = 0, cap = st.st_size + 2, r;
	char *p = malloc(cap);
	if (!p) fail("out of memory");
	while ((r = fread(p + n, 1, cap - n - 1, f)) > 0) {
		n += r;
		if (cap - n < 2 && !(p = realloc(p, cap *= 2))) fail("out of memory");
	}
	fclose(f);
	p[n] = 0;
	*len = n;
	return p;
}

typedef struct { char kind; char *s; } Arg;

static bool ends(const char *s, const char *e) {
	size_t n = strlen(s), m = strlen(e);
	return n > m && !strcmp(s + n - m, e);
}

static _Noreturn void usage(void) {
	fprintf(stderr, "usage: c17 [-cEgs] [-D name[=value]] [-I dir] [-L dir] [-o file] [-O level] [-U name] file.. [-l lib]\n");
	exit(2);
}

static void lib(char *l, char **dirs, int n) {
	for (int i = 0; i < n; i++) {
		char *path = fmt("%s/lib%s.a", dirs[i], l);
		int len;
		char *d = readall(path, &len);
		if (d) { addfile(path, d, len); return; }
	}
	fail("there's no library %s", l);
}

int main(int argc, char **argv) {
	Arg *a = mk((argc + 1) * sizeof *a);
	int n = 0, nin = 0;
	bool c = false, pp = false, strip = false, opts = true;
	char **libdirs = mk((argc + 1) * sizeof *libdirs);
	int nlib = 0;
	incdirs = mk((argc + 1) * sizeof *incdirs);
	// options may come between files, as the order of -l matters
	for (int i = 1; i < argc; i++) {
		char *s = argv[i];
		if (!opts || s[0] != '-' || !s[1]) { a[n++] = (Arg){ 'f', s }; nin++; continue; }
		if (!strcmp(s, "--")) { opts = false; continue; }
		for (s++; *s; s++) {
			if (strchr("DILUloBR", *s)) {
				char k = *s, *v = s[1] ? s + 1 : argv[++i];
				if (!v) usage();
				if (k == 'I') incdirs[nincdirs++] = v;
				else if (k == 'L') libdirs[nlib++] = v;
				else if (k == 'o') outname = v;
				else if (k != 'B' && k != 'R') { a[n++] = (Arg){ k, v }; if (k == 'l') nin++; }
				break;
			}
			if (*s == 'O') {
				if (!s[1] && i + 1 < argc && argv[i + 1][0] >= '0' && argv[i + 1][0] <= '9' && !argv[i + 1][1]) i++;
				break;
			}
			if (*s == 'c') c = true;
			else if (*s == 'E') pp = true;
			else if (*s == 's') strip = true;
			else if (*s == 'G') fail("-G: waxos has no shared libraries");
			else if (*s != 'g') usage();
		}
	}
	if (!nin) usage();
	char *root = getenv("C17ROOT");
	if (!root) root = "";
	incdirs[nincdirs++] = fmt("%s/usr/include", root);
	libdirs[nlib++] = fmt("%s/usr/lib", root);
	if (c && outname) {
		int k = 0;
		for (int i = 0; i < n; i++) k += a[i].kind == 'f';
		if (k > 1) fail("-c with -o takes one file");
	}
	// what libc needs is looked for even when nothing else does
	static Symb start = { .name = "_start", .from = "c17" };
	// libc comes last, & main can be in a library before it, as with -l y
	static Symb mainsym = { .name = "__main", .from = "c17" };
	static Symb *starts[] = { &start, &mainsym };
	static Unit first = { starts, 2, 2 };
	if (!c && !pp) addunit(&first, "c17");
	for (int i = 0; i < n; i++) {
		char *s = a[i].s;
		if (a[i].kind == 'l') { if (!c && !pp) lib(s, libdirs, nlib); continue; }
		if (a[i].kind != 'f') continue;
		if (!ends(s, ".c")) {
			if (c || pp) continue;
			int len;
			char *d = readall(s, &len);
			if (!d) fail("%s: can't read it", s);
			addfile(s, d, len);
			continue;
		}
		ppinit();
		for (int j = 0; j < n; j++)
			if (a[j].kind == 'D') cmdmacro(a[j].s, false);
		for (int j = 0; j < n; j++)
			if (a[j].kind == 'U') cmdmacro(a[j].s, true);
		Tok *t = preprocess(s);
		if (pp) {
			FILE *f = outname ? fopen(outname, "w") : stdout;
			if (!f) fail("%s: can't write it", outname);
			printtoks(t, f);
			if (fflush(f)) fail("write error");
			continue;
		}
		Unit *u = mk(sizeof *u);
		parse(lexed(t), u);
		if (c) {
			char *o = (char *)outname;
			if (!o) {
				char *b = strrchr(s, '/');
				b = b ? b + 1 : s;
				o = fmt("%.*s.o", (int)strlen(b) - 2, b);
			}
			writeobj(u, o);
		} else addunit(u, s);
	}
	if (c || pp) return 0;
	lib("c", libdirs, nlib);
	const char *o = outname ? outname : "a.out";
	linkall(o, strip);
	mode_t m = umask(0);
	umask(m);
	if (chmod(o, 0777 & ~m)) fail("%s: can't make it executable", o);
	return 0;
}
