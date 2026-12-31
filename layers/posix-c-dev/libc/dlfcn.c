// Loads .o files into the program. One is a wasm module that takes what it lacks from "env". The linker gives a program with dlopen
// all of libc, & a list of all its names. dlopen makes a small module with what the file lacks: a func for each function, which calls it
// through the table, & a global for each address. The file's imports are changed to those, & the pointers in its data are filled in here.
// Each thread has a table of its own, so the others are given what's new in it. A new thread gets a copy.
// Files are never unloaded, & can't have _Thread_local data of their own
#include "wax.h"
#include "mod.h"
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

enum { FUNC, DATA, TLS };
enum { TABLE = 1 << 20 }; // the stack is below this, & no table is that long, so an address that's less is a function's
typedef struct { const char *name; unsigned at; int kind; } Sym;
extern const Sym __symtab[]; // from the linker. A TLS one is at a place in the thread's own data
extern char __heap_base[];
extern void (*__threadown)(void); // in thread.c

typedef struct Obj {
	struct Obj *next;
	char *path;
	dev_t dev;
	ino_t ino;
	int global, inst;
	char *data;
	int size, tbase, ntab;
	int nsym;
	Sym *syms;           // a function's at is 0 till it's asked for
	void (*own)(int);    // sets its globals for thread-local data to those of this thread
} Obj;
static Obj *objs, **last = &objs;
static Obj self;         // the program, for dlopen(NULL)

static _Thread_local char why[300];
static _Thread_local int failed;

char *dlerror(void) {
	if (!failed) return NULL;
	failed = 0;
	return why;
}
static void *fail(const char *f, const char *a, const char *b) {
	snprintf(why, sizeof why, f, a, b);
	failed = 1;
	return NULL;
}

// Where this thread's data starts
static unsigned tlsbase(void) {
	const Sym *s = __symtab;
	while (strcmp(s->name, "errno")) s++;
	return (unsigned)&errno - s->at;
}
static unsigned address(Obj *o, Sym *s) {
	if (s->kind == FUNC && !s->at) {
		int i = __table_export(o->inst, s->name, strlen(s->name));
		s->at = i < 0 ? 0 : i;
	}
	return s->at;
}
static unsigned within(Obj *o, const char *name) {
	for (int i = 0; i < o->nsym; i++)
		if (!strcmp(o->syms[i].name, name)) return address(o, &o->syms[i]);
	return 0;
}
// The name in the program or the files with RTLD_GLOBAL
static int find(const char *name, unsigned *at, int *kind) {
	for (const Sym *s = __symtab; s->name; s++)
		if (!strcmp(s->name, name)) { *at = s->at; *kind = s->kind; return 1; }
	for (Obj *o = objs; o; o = o->next)
		if (o->global && (*at = within(o, name))) {
			*kind = *at < TABLE ? FUNC : DATA;
			return 1;
		}
	return 0;
}

// Reading a file. Past its end all is 0, & bad is set
typedef struct { const unsigned char *p, *end; int bad; } Rd;
static int byte(Rd *r) {
	if (r->p < r->end) return *r->p++;
	r->bad = 1;
	return 0;
}
static unsigned number(Rd *r) {
	unsigned v = 0;
	for (int s = 0, c = 128; c & 128 && s < 35; s += 7) v |= (unsigned)((c = byte(r)) & 127) << s;
	return v;
}
static int whole(Rd *r) {
	unsigned v = 0;
	int s = 0, c = 128;
	for (; c & 128 && s < 35; s += 7) v |= (unsigned)((c = byte(r)) & 127) << s;
	return c & 64 && s < 32 ? v | -1u << s : v;
}
// how many of something that takes a byte or more each
static int count(Rd *r) {
	if (!r->p) return 0; // a section that isn't there
	unsigned n = number(r);
	if (n > (unsigned)(r->end - r->p)) { r->bad = 1; r->p = r->end; return 0; }
	return n;
}
typedef struct { const char *s; int n; } Text;
static Text text(Rd *r) {
	int n = count(r);
	Text t = { (const char *)r->p, n };
	r->p += n;
	return t;
}
static int is(Text t, const char *s) { return (size_t)t.n == strlen(s) && !memcmp(t.s, s, t.n); }

// What's known of a file while it's loaded. A global's base: 0 a number, 1 from its data, 2 from its part of the table
typedef struct { int base; unsigned at; int tls; } Glob;
typedef struct {
	const char *path;
	Rd sec[13], wax;   // its sections by id, & the one named waxlink
	Rd *types;
	int ntype, nimp, nimpg, nglob, nelem;
	struct Imp { unsigned at; Text name; } *imps; // the place in the table of each function it imports, 0 for the system's
	int now;           // whether their types are looked at
	Glob *globs;
	int *elems;        // the functions in its part of the table
	wasm_buf m, glue, body;
} File;

static void *zeros(int n, int size) { return calloc(n + 1, size); }

static int sections(File *f, Rd r) {
	static const char magic[] = "\0asm\1\0\0";
	if (r.end - r.p < 8 || memcmp(r.p, magic, 8)) { fail("%s: not a .o file%s", f->path, ""); return -1; }
	r.p += 8;
	while (r.p < r.end) {
		int id = byte(&r);
		Text t = text(&r);
		Rd s = { (const unsigned char *)t.s, (const unsigned char *)t.s + t.n };
		if (!id && is(text(&s), "waxlink")) f->wax = s;
		else if (id && id < 13) f->sec[id] = s;
	}
	if (r.bad || !f->wax.p) { fail("%s: not made by c17 -c%s", f->path, ""); return -1; }
	Rd t = f->sec[1];
	f->ntype = count(&t);
	if (!(f->types = zeros(f->ntype, sizeof *f->types))) return -1;
	for (int i = 0; i < f->ntype; i++) {
		f->types[i] = t;
		if (byte(&t) != 0x60) { fail("%s: it has types that C has not%s", f->path, ""); return -1; }
		text(&t);
		text(&t);
	}
	return 0;
}

static int wrong; // which import has other types than the file wants, + 1. The glue sets it when it's made

// Whether the file has the address of function i. Such an import can have any type, as `int f();` says nothing of params
static int pointed(File *f, int i) {
	int k = 0;
	while (k < f->nelem && f->elems[k] != i) k++;
	return k < f->nelem;
}
// The imports, & in f->glue the module they come from
static int imports(File *f) {
	Rd r = f->sec[2];
	wasm_buf in = {0}, types = {0}, fn = {0}, glob = {0}, ex = {0}, code = {0}, own = {0}, look = {0}, *g = &f->glue;
	int n = count(&r), nfn = 0, ng = 0, e = -1;
	f->imps = zeros(n, sizeof *f->imps);
	int most = n + count(&(Rd){ f->sec[6].p, f->sec[6].end });
	f->globs = zeros(most, sizeof *f->globs);
	if (!f->imps || !f->globs) return -1;
	wasm_uint(&in, n);
	for (int i = 0; i < n; i++) {
		const unsigned char *from = r.p;
		Text mod = text(&r), name = text(&r);
		int kind = byte(&r), env = is(mod, "env");
		unsigned at = 0;
		int what = FUNC, special = kind == 1 || kind == 2 || kind == 4 || is(name, "__stack_pointer") || is(name, "__memory_base") || is(name, "__table_base");
		if (r.bad) break;
		if (kind == 3 && is(name, "__tls_base")) { fail("%s: it has _Thread_local data%s", f->path, ""); goto end; }
		if (env && !special) {
			char s[200];
			snprintf(s, sizeof s, "%.*s", name.n, name.s);
			if (!find(s, &at, &what)) { fail("%s: %s isn't defined", f->path, s); goto end; }
			if ((kind == 0) != (what == FUNC)) { fail("%s: %s is both a function & data", f->path, s); goto end; }
			if (kind == 0 && !at) { fail("%s: no room for %s", f->path, s); goto end; }
			char num[12];
			int len = snprintf(num, sizeof num, "%d", i);
			__wasm_name(&in, "rt", 2);
			__wasm_name(&in, num, len);
			__wasm_name(&ex, num, len);
			wasm_op(&in, kind);
			wasm_op(&ex, kind);
			if (kind == 0) {
				unsigned t = number(&r);
				if (t >= (unsigned)f->ntype) { r.bad = 1; break; }
				if (f->now && !pointed(f, f->nimp)) {
					// if (!(table[at] is a t)) { wrong = nimp + 1; return; }
					wasm_op(&look, 0x41); wasm_int(&look, at);
					wasm_op(&look, 0x25); wasm_uint(&look, 0);
					wasm_op(&look, 0xfb14); wasm_int(&look, t);
					wasm_put(&look, "\x45\x04\x40", 3);
					wasm_op(&look, 0x41); wasm_int(&look, (int)&wrong);
					wasm_op(&look, 0x41); wasm_int(&look, f->nimp + 1);
					wasm_put(&look, "\x36\2\0\x0f\x0b", 5);
				}
				f->imps[f->nimp++] = (struct Imp){ at, name };
				wasm_uint(&in, t);
				wasm_uint(&fn, t);
				wasm_uint(&ex, nfn++);
				Rd p = f->types[t];
				byte(&p);
				int np = count(&p);
				f->body.n = 0;
				wasm_uint(&f->body, 0);
				for (int j = 0; j < np; j++) { wasm_op(&f->body, 0x20); wasm_uint(&f->body, j); }
				wasm_op(&f->body, 0x41);
				wasm_int(&f->body, at);
				wasm_op(&f->body, 0x11);
				wasm_uint(&f->body, t);
				wasm_uint(&f->body, 0);
				wasm_op(&f->body, 0x0b);
				wasm_uint(&code, f->body.n);
				wasm_put(&code, f->body.p, f->body.n);
			} else {
				byte(&r);
				byte(&r);
				int tls = what == TLS;
				wasm_op(&in, 0x7f);
				wasm_op(&in, tls);
				wasm_op(&glob, 0x7f);
				wasm_op(&glob, tls);
				if (tls) { wasm_op(&glob, 0x23); wasm_uint(&glob, 0); }
				wasm_op(&glob, 0x41);
				wasm_int(&glob, (int)at);
				if (tls) {
					wasm_op(&glob, 0x6a);
					wasm_op(&own, 0x20); wasm_uint(&own, 0);
					wasm_op(&own, 0x41); wasm_int(&own, at);
					wasm_op(&own, 0x6a);
					wasm_op(&own, 0x24); wasm_uint(&own, SHARED + ng);
					at += tlsbase();
				}
				wasm_op(&glob, 0x0b);
				wasm_uint(&ex, SHARED + ng++);
				f->globs[f->nglob++] = (Glob){ 0, at, tls };
			}
			continue;
		}
		if (kind == 0) {
			number(&r);
			f->nimp++;
		} else if (kind == 1) { byte(&r); if (byte(&r) & 1) number(&r); number(&r); }
		else if (kind == 2) { if (byte(&r) & 1) number(&r); number(&r); }
		else if (kind == 3) {
			byte(&r);
			byte(&r);
			f->globs[f->nglob++] = (Glob){ is(name, "__memory_base") ? 1 : is(name, "__table_base") ? 2 : 0 };
		} else { byte(&r); number(&r); }
		if (env && kind == 2) __wasm_mem(&in);
		else if (r.p > from) wasm_put(&in, from, r.p - from);
	}
	if (r.bad) { fail("%s: this file is damaged%s", f->path, ""); goto end; }
	f->nimpg = f->nglob;
	__wasm_section(&f->m, 2, &in);

	// the types are the file's, & two more, for own & look
	wasm_put(g, "\0asm\1\0\0\0", 8);
	Rd t = f->sec[1];
	count(&t);
	wasm_uint(&types, f->ntype + 2);
	wasm_put(&types, t.p, t.end - t.p);
	wasm_put(&types, "\x60\1\x7f\0\x60\0\0", 7);
	__wasm_section(g, 1, &types);
	wasm_uint(&types, 2 + SHARED);
	__wasm_mem(&types);
	wasm_put(&types, "\3env\x19__indirect_function_table\1\x70\0", 34);
	if (SHARED) wasm_put(&types, "\3env\x0a__tls_base\3\x7f\0", 18);
	__wasm_section(g, 2, &types);
	wasm_uint(&types, nfn + 2);
	wasm_put(&types, fn.p, fn.n);
	wasm_uint(&types, f->ntype);
	wasm_uint(&types, f->ntype + 1);
	__wasm_section(g, 3, &types);
	wasm_uint(&types, ng);
	wasm_put(&types, glob.p, glob.n);
	__wasm_section(g, 6, &types);
	wasm_uint(&types, nfn + ng + 1);
	wasm_put(&types, ex.p, ex.n);
	__wasm_name(&types, "own", 3);
	wasm_op(&types, 0);
	wasm_uint(&types, nfn);
	__wasm_section(g, 7, &types);
	wasm_uint(&types, nfn + 1);
	__wasm_section(g, 8, &types);
	wasm_uint(&types, nfn + 2);
	wasm_put(&types, code.p, code.n);
	wasm_uint(&types, own.n + 2);
	wasm_uint(&types, 0);
	wasm_put(&types, own.p, own.n);
	wasm_op(&types, 0x0b);
	wasm_uint(&types, look.n + 2);
	wasm_uint(&types, 0);
	wasm_put(&types, look.p, look.n);
	wasm_op(&types, 0x0b);
	__wasm_section(g, 10, &types);
	g->__full |= in.__full | fn.__full | glob.__full | ex.__full | code.__full | own.__full | look.__full | f->body.__full;
	e = 0;
end:
	wasm_free(&in);
	wasm_free(&types);
	wasm_free(&fn);
	wasm_free(&glob);
	wasm_free(&ex);
	wasm_free(&code);
	wasm_free(&own);
	wasm_free(&look);
	return e;
}

// steps over a constant expression
static void skipexpr(Rd *r) {
	for (int c; !r->bad && (c = byte(r)) != 0x0b; )
		if (c == 0x41 || c == 0x42 || c == 0x23) number(r);
		else if (c == 0x43 || c == 0x44)
			for (int i = c == 0x43 ? 4 : 8; i; i--) byte(r);
}
// Its part of the table
static int elems(File *f) {
	Rd r = f->sec[9];
	int n = count(&r);
	if (!(f->elems = zeros(r.end - r.p, sizeof *f->elems))) return -1;
	while (n--) {
		int c = number(&r);
		if (c == 3) byte(&r);
		else if (c || f->nelem) { fail("%s: it has a table that C has not%s", f->path, ""); return -1; }
		else skipexpr(&r);
		for (int k = count(&r); k; k--) {
			int i = number(&r);
			if (!c) f->elems[f->nelem++] = i;
		}
	}
	if (r.bad) { fail("%s: this file is damaged%s", f->path, ""); return -1; }
	return 0;
}
// Its globals. One with the address of a function from elsewhere gets what the rest of the program has for that
static int globals(File *f) {
	Rd g = f->sec[6];
	wasm_buf b = {0};
	int n = count(&g);
	wasm_uint(&b, n);
	while (n-- && !g.bad) {
		const unsigned char *from = g.p;
		byte(&g);
		byte(&g);
		Glob v = {0};
		Rd x = g;
		skipexpr(&g);
		// c17's are all global.get BASE, i32.const N, i32.add
		if (byte(&x) == 0x23) {
			unsigned base = number(&x);
			if (base < (unsigned)f->nimpg && byte(&x) == 0x41) v = (Glob){ f->globs[base].base, whole(&x) };
		}
		unsigned at = 0;
		if (v.base == 2 && v.at < (unsigned)f->nelem && f->elems[v.at] < f->nimp) at = f->imps[f->elems[v.at]].at;
		if (at) {
			v = (Glob){ 0, at };
			wasm_put(&b, from, 2);
			wasm_op(&b, 0x41);
			wasm_int(&b, at);
			wasm_op(&b, 0x0b);
		} else wasm_put(&b, from, g.p - from);
		f->globs[f->nglob++] = v;
	}
	if (g.bad) { fail("%s: this file is damaged%s", f->path, ""); return -1; }
	__wasm_section(&f->m, 6, &b);
	wasm_free(&b);
	return 0;
}

static unsigned value(Obj *o, Glob *g) { return g->at + (g->base == 1 ? (unsigned)o->data : g->base == 2 ? o->tbase : 0); }

// Room for its data, which is in the order waxlink has it
static int room(File *f, Obj *o) {
	unsigned at = 0, align = 16;
	for (int n = count(&f->wax); n; n--) {
		number(&f->wax);
		unsigned size = number(&f->wax), al = number(&f->wax);
		if (!al || al & (al - 1) || size > INT_MAX || at > INT_MAX || al > 65536) { fail("%s: this file is damaged%s", f->path, ""); return -1; }
		if (al > align) align = al;
		at = ((at + al - 1) & -al) + size + !size;
	}
	o->size = at;
	o->ntab = f->nelem;
	at = (at + align) & -align;
	o->data = aligned_alloc(align, at);
	if (!o->data) return -1;
	memset(o->data, 0, at);
	o->tbase = __table_more(f->nelem);
	return o->tbase < 0 ? -1 : 0;
}

// Fills in the pointers in its data
static int pointers(File *f, Obj *o) {
	Rd *w = &f->wax;
	for (int n = count(w); n; n--) { byte(w); number(w); }
	for (int n = count(w); n; n--) {
		unsigned in = number(w), off = number(w), to = number(w);
		int add = whole(w);
		if (in >= (unsigned)f->nglob || to >= (unsigned)f->nglob || f->globs[in].base != 1 || f->globs[in].at + off > (unsigned)o->size - 4) w->bad = 1;
		if (w->bad) { fail("%s: this file is damaged%s", f->path, ""); return -1; }
		if (f->globs[to].tls) { fail("%s: its data has the address of something _Thread_local%s", f->path, ""); return -1; }
		unsigned v = value(o, &f->globs[to]) + add;
		memcpy(o->data + f->globs[in].at + off, &v, 4);
	}
	return 0;
}

static int names(File *f, Obj *o) {
	Rd r = f->sec[7];
	int n = count(&r);
	if (!(o->syms = zeros(n, sizeof *o->syms))) return -1;
	for (; n; n--) {
		Text t = text(&r);
		int kind = byte(&r);
		unsigned i = number(&r);
		if (r.bad) return -1;
		Sym s = { strndup(t.s, t.n), 0, kind ? DATA : FUNC };
		if (!s.name) return -1;
		if (kind == 0) {
			// what the file itself has as its address
			for (int j = 0; j < f->nelem && !s.at; j++)
				if ((unsigned)f->elems[j] == i) s.at = o->tbase + j;
		} else if (kind == 3 && i < (unsigned)f->nglob) s.at = value(o, &f->globs[i]);
		else continue;
		o->syms[o->nsym++] = s;
	}
	return 0;
}

static int load(File *f, Obj *o, Rd all) {
	if (sections(f, all) || elems(f)) return -1;
	wasm_put(&f->m, "\0asm\1\0\0\0", 8);
	static const char order[] = { 1, 2, 3, 6, 7, 9, 12, 10, 11 };
	for (int i = 0; i < (int)sizeof order; i++) {
		int id = order[i];
		if (id == 2) { if (imports(f)) return -1; }
		else if (id == 6) { if (globals(f)) return -1; }
		else if (f->sec[id].p) {
			wasm_buf b = {0};
			wasm_put(&b, f->sec[id].p, f->sec[id].end - f->sec[id].p);
			__wasm_section(&f->m, id, &b);
			wasm_free(&b);
		}
	}
	char e[200];
	if (room(f, o)) return -1;
	wrong = 0;
	int rt = __wasm_new(&f->glue, 0, 0, 0, e);
	if (wrong) {
		Text t = f->imps[wrong - 1].name;
		snprintf(e, sizeof e, "%.*s", t.n, t.s);
		fail("%s: %s has other types", f->path, e);
		__wax_drop(rt);
		return -1;
	}
	if (rt < 0 || (o->inst = __wasm_new(&f->m, rt, (int)o->data, o->tbase, e)) < 0) { fail("%s: %s", f->path, e); return -1; }
	int own = __table_export(rt, "own", 3);
	if (own < 0) return -1;
	o->own = (void (*)(int))own;
	return pointers(f, o) || names(f, o) || __table_share(o->tbase) ? -1 : 0;
}

// For a new thread, whose globals are copies of another's. If a file is being loaded it waits for that
static void mine(void) {
	unsigned at = tlsbase();
	TAKE(&__table_lock);
	for (Obj *o = objs; o; o = o->next) o->own(at);
	GIVE(&__table_lock);
}

static unsigned char *slurp(int fd, int n) {
	unsigned char *p = malloc(n + 1);
	int at = 0;
	for (int k; p && at < n; at += k)
		if ((k = read(fd, p + at, n - at)) <= 0) { free(p); return NULL; }
	return p;
}
static void *opened(const char *path, int how) {
	struct stat st;
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0 || fstat(fd, &st)) {
		fail("%s: %s", path, strerror(errno));
		if (fd >= 0) close(fd);
		return NULL;
	}
	for (Obj *o = objs; o; o = o->next)
		if (o->dev == st.st_dev && o->ino == st.st_ino) {
			close(fd);
			if (how & RTLD_GLOBAL) o->global = 1;
			return o;
		}
	__threadown = mine;
	File f = { .path = path, .now = how & RTLD_NOW };
	Obj *o = calloc(1, sizeof *o);
	unsigned char *p = st.st_size > 1 << 30 ? NULL : slurp(fd, st.st_size);
	close(fd);
	int e = -1;
	failed = 0;
	if (!p) fail("%s: can't read it%s", path, "");
	else if (o && (o->path = strdup(path))) e = load(&f, o, (Rd){ p, p + st.st_size });
	if (e) {
		if (!failed) fail("%s: out of memory%s", path, "");
		// what's been put in the table may still point to its data, so that stays
		o = NULL;
	} else {
		o->dev = st.st_dev;
		o->ino = st.st_ino;
		o->global = (how & RTLD_GLOBAL) != 0;
		*last = o;
		last = &o->next;
	}
	free(p);
	free(f.types);
	free(f.imps);
	free(f.globs);
	free(f.elems);
	wasm_free(&f.m);
	wasm_free(&f.glue);
	wasm_free(&f.body);
	return o;
}
// A name with no / is looked for in /usr/lib
void *dlopen(const char *p, int how) {
	char b[PATH_MAX];
	if (!p) return &self;
	if (!(how & (RTLD_LAZY | RTLD_NOW))) return fail("%s: RTLD_LAZY or RTLD_NOW is needed%s", p, "");
	if (!strchr(p, '/')) {
		if (snprintf(b, sizeof b, "/usr/lib/%s", p) >= (int)sizeof b) return fail("%s: %s", p, strerror(ENAMETOOLONG));
		p = b;
	}
	TAKE(&__table_lock);
	void *o = opened(p, how);
	GIVE(&__table_lock);
	return o;
}
static int known(void *h) {
	Obj *o = objs;
	while (o && o != h) o = o->next;
	return h == &self || o;
}
void *dlsym(void *restrict h, const char *restrict name) {
	unsigned at = 0;
	int kind = FUNC;
	TAKE(&__table_lock);
	int ok = known(h);
	if (h == &self) find(name, &at, &kind);
	else if (ok)
		at = within(h, name);
	GIVE(&__table_lock);
	if (!ok) return fail("%s: not a handle from dlopen%s", name, "");
	if (kind == TLS) at += tlsbase();
	return at ? (void *)at : fail("%s isn't defined%s", name, "");
}
int dlclose(void *h) {
	if (known(h)) return 0;
	fail("not a handle from dlopen%s%s", "", "");
	return -1;
}

// The name in s that's at a, or for data the last one before it
static void nearest(const Sym *s, int n, unsigned a, int fn, Dl_info_t *i) {
	for (; n--; s++)
		if (s->at && (fn ? s->kind == FUNC && s->at == a : s->kind == DATA && s->at <= a && s->at >= (unsigned)i->dli_saddr)) {
			i->dli_sname = s->name;
			i->dli_saddr = (void *)s->at;
		}
}
static char *program(void) {
	static char **args;
	int n, size;
	if (!args) {
		__wasi_args_sizes_get(&n, &size);
		if (!(args = malloc((n + 1) * sizeof *args + size))) return NULL;
		__wasi_args_get(args, (char *)(args + n + 1));
	}
	return *args;
}
int dladdr(const void *restrict p, Dl_info_t *restrict i) {
	unsigned a = (unsigned)p;
	int fn = a < TABLE, n = 0;
	TAKE(&__table_lock);
	Obj *o = objs;
	*i = (Dl_info_t){0};
	for (; o; o = o->next) {
		nearest(o->syms, o->nsym, a, fn, i);
		if (fn ? i->dli_sname || a - o->tbase < (unsigned)o->ntab : a - (unsigned)o->data < (unsigned)o->size) break;
		*i = (Dl_info_t){0};
	}
	GIVE(&__table_lock);
	if (o) {
		i->dli_fname = o->path;
		i->dli_fbase = o->data;
		return 1;
	}
	while (__symtab[n].name) n++;
	nearest(__symtab, n, a, fn, i);
	if (fn ? !i->dli_sname : p >= (void *)__heap_base) {
		fail("no loaded file has this address%s%s", "", "");
		return 0;
	}
	i->dli_fname = program();
	i->dli_fbase = (void *)TABLE;
	return 1;
}
