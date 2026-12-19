// Reads & writes .o & .a files, & joins them into a program.
// Our .o: "waxobj2\n", how many symbols, then each symbol with its code or data & what to fill in there.
// Numbers are as wasm has them; a text has its length in front. .a files are as everywhere.
// Only what _start needs gets in the program. Its memory: the stack, 1 MiB, then data, then what malloc takes.
// The stack grows down, so one that's too deep goes past 0, which traps
#include "c17.h"

enum { STACK = 1 << 20 };

static void puts1(Buf *b, const char *s) {
	if (!s) s = "";
	uleb(b, strlen(s));
	putn(b, s, strlen(s));
}

void writeobj(Unit *u, const char *path) {
	Buf b = {0};
	putn(&b, "waxobj2\n", 8);
	uleb(&b, u->n);
	for (int i = 0; i < u->n; i++) u->s[i]->idx = i;
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		put1(&b, s->kind);
		put1(&b, s->local | s->weak << 1);
		puts1(&b, s->name);
		puts1(&b, s->sig);
		puts1(&b, s->mod);
		puts1(&b, s->field);
		uleb(&b, s->size);
		uleb(&b, s->align);
		uleb(&b, s->inl);
		uleb(&b, s->code.n);
		if (s->code.n) putn(&b, s->code.p, s->code.n);
		uleb(&b, s->nrel);
		for (int j = 0; j < s->nrel; j++) {
			Rel *r = &s->rel[j];
			uleb(&b, r->off);
			put1(&b, r->kind);
			sleb(&b, r->add);
			uleb(&b, r->to ? r->to->idx + 1 : 0);
			puts1(&b, r->sig);
		}
	}
	FILE *f = fopen(path, "wb");
	if (!f || fwrite(b.p, 1, b.n, f) != (size_t)b.n || fclose(f)) fail("%s: can't write it", path);
}

static const unsigned char *rp, *re;
static const char *rname;

static u64 ru(void) {
	u64 v = 0;
	for (int s = 0;; s += 7) {
		if (rp >= re || s > 63) fail("%s: this file is damaged", rname);
		v |= (u64)(*rp & 127) << s;
		if (!(*rp++ & 128)) return v;
	}
}
static i64 rs(void) {
	i64 v = 0;
	int s = 0, c;
	do {
		if (rp >= re || s > 63) fail("%s: this file is damaged", rname);
		c = *rp++;
		v |= (u64)(c & 127) << s;
		s += 7;
	} while (c & 128);
	return s < 64 && c & 64 ? (i64)(v | -1ull << s) : v;
}
static const unsigned char *rbytes(int n) {
	if (n < 0 || n > re - rp) fail("%s: this file is damaged", rname);
	rp += n;
	return rp - n;
}
static char *rstr(void) {
	int n = ru();
	const unsigned char *p = rbytes(n);
	return n ? intern((const char *)p, n)->s : NULL;
}

static bool isobj(const char *d, int n) { return n >= 8 && !memcmp(d, "waxobj2\n", 8); }

static Unit *readobj(const char *d, int len, const char *from) {
	rp = (const unsigned char *)d + 8;
	re = (const unsigned char *)d + len;
	rname = from;
	Unit *u = mk(sizeof *u);
	u->n = ru();
	if (u->n < 0 || u->n > len) fail("%s: this file is damaged", from);
	u->s = mk((u->n + 1) * sizeof *u->s);
	for (int i = 0; i < u->n; i++) u->s[i] = mk(sizeof **u->s);
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		s->kind = *rbytes(1);
		int f = *rbytes(1);
		s->local = f & 1;
		s->weak = f >> 1 & 1;
		s->name = rstr();
		s->sig = rstr();
		s->mod = rstr();
		s->field = rstr();
		s->size = ru();
		s->align = ru();
		s->inl = ru();
		s->code.n = ru();
		s->code.p = (unsigned char *)rbytes(s->code.n);
		if (s->inl < 0 || s->inl > s->code.n) fail("%s: this file is damaged", from);
		s->nrel = ru();
		s->rel = mk((s->nrel + 1) * sizeof *s->rel);
		for (int j = 0; j < s->nrel; j++) {
			Rel *r = &s->rel[j];
			r->off = ru();
			r->kind = *rbytes(1);
			r->add = rs();
			unsigned t = ru();
			if (t > (unsigned)u->n) fail("%s: this file is damaged", from);
			r->to = t ? u->s[t - 1] : NULL;
			r->sig = rstr();
		}
	}
	return u;
}

// Global symbols by name
static Symb *table[4096];

static Symb **slot(const char *n) {
	unsigned h = 5381;
	for (const char *p = n; *p; p++) h = h * 33 + (unsigned char)*p;
	Symb **s = &table[h & 4095];
	while (*s && strcmp((*s)->name, n)) s = &(*s)->hnext;
	return s;
}

static Symb **all;
static int nall, call;

void addunit(Unit *u, const char *from) {
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		s->from = (char *)from;
		if (s->local && s->kind != S_UNDEF) continue;
		if (s->local) fail("%s: %s is static but isn't defined", from, s->name);
		Symb **p = slot(s->name), *o = *p;
		if (o) {
			if (s->kind == S_UNDEF) continue;
			if (o->kind != S_UNDEF) {
				if (s->weak || s->kind == S_IMPORT) continue;
				if (!o->weak) fail("%s is defined in both %s & %s", s->name, o->from, from);
			}
			s->hnext = o->hnext;
			o->hnext = NULL;
		}
		*p = s;
	}
}

static bool wanted(Unit *u) {
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		if (s->local || s->kind == S_UNDEF) continue;
		Symb *o = *slot(s->name);
		if (o && o->kind == S_UNDEF) return true;
	}
	return false;
}

// Adds a .o, or the parts of a .a that define what's missing so far
void addfile(const char *path, char *d, int len) {
	if (isobj(d, len)) { addunit(readobj(d, len, path), path); return; }
	if (len < 8 || memcmp(d, "!<arch>\n", 8)) fail("%s: it isn't a .c, .o or .a file", path);
	Unit **u = NULL;
	int n = 0, cap = 0;
	for (int at = 8; at + 60 <= len;) {
		char num[11] = {0};
		memcpy(num, d + at + 48, 10);
		int sz = atoi(num);
		at += 60;
		if (sz < 0 || sz > len - at) fail("%s: this file is damaged", path);
		if (isobj(d + at, sz)) {
			if (n == cap) u = realloc(u, (cap = cap ? cap * 2 : 64) * sizeof *u);
			if (!u) fail("out of memory");
			u[n++] = readobj(d + at, sz, path);
		}
		at += sz + (sz & 1);
	}
	for (bool more = true; more;) {
		more = false;
		for (int i = 0; i < n; i++)
			if (u[i] && wanted(u[i])) {
				addunit(u[i], path);
				u[i] = NULL;
				more = true;
			}
	}
	free(u);
}

static int missing;

static Symb *def(Symb *s) {
	if (s->local) return s;
	return *slot(s->name);
}

static void use(Symb *s) {
	if (s->live) return;
	s->live = true;
	if (nall == call) all = realloc(all, (call = call ? call * 2 : 256) * sizeof *all);
	if (!all) fail("out of memory");
	all[nall++] = s;
}

static char **types;
static int ntypes, ctypes;

static int typeidx(const char *sig) {
	for (int i = 0; i < ntypes; i++)
		if (!strcmp(types[i], sig)) return i;
	if (ntypes == ctypes) types = realloc(types, (ctypes = ctypes ? ctypes * 2 : 64) * sizeof *types);
	if (!types) fail("out of memory");
	types[ntypes] = (char *)sig;
	return ntypes++;
}

static void section(Buf *o, int id, Buf *b) {
	put1(o, id);
	uleb(o, b->n);
	putn(o, b->p, b->n);
	b->n = 0;
}

static const char *const heap = "__heap_base";

// Reads the types of s's locals. Gives where its code starts, with *runs of them & *n locals
static int locals(Symb *s, int *runs, int *n) {
	rp = s->code.p;
	re = rp + s->code.n;
	rname = s->from;
	*runs = ru();
	*n = 0;
	for (int i = 0; i < *runs; i++) {
		*n += ru();
		rbytes(1);
	}
	return rp - s->code.p;
}

// Puts t's code in b in place of a call. Its args are on the stack. If it takes them in order, once each, they stay
// there. Else they go in new locals from base on, whose types are in more. Calls in the same function share those
static void inlined(Buf *b, Symb *t, Buf *more, int base) {
	int runs, nl, np = strchr(t->sig, '>') - t->sig, k = 0;
	int at = locals(t, &runs, &nl);
	while (k < np && k < t->nrel && t->rel[k].add == k && t->rel[k].off == at + k + 1) k++;
	if (k == np && t->nrel == np) {
		putn(b, t->code.p + at + np, t->inl - at - np);
		return;
	}
	int *to = mk((np + 1) * sizeof *to);
	for (int i = 0; i < np; i++) {
		// the next one of its type that an earlier param doesn't have
		int l = 0;
		for (int j = 0; j < i; j++)
			if (t->sig[j] == t->sig[i]) l = to[j] + 1;
		while (l < more->n && more->p[l] != t->sig[i]) l++;
		if (l == more->n) put1(more, t->sig[i]);
		to[i] = l;
	}
	for (int i = np - 1; i >= 0; i--) {
		// the first is often what it starts with
		bool tee = !i && k;
		put1(b, tee ? 0x22 : 0x21);
		uleb(b, base + to[i]);
	}
	if (k) at++;
	for (int i = k > 0; i < t->nrel; i++) {
		putn(b, t->code.p + at, t->rel[i].off - at);
		at = t->rel[i].off;
		uleb(b, base + to[t->rel[i].add]);
	}
	putn(b, t->code.p + at, t->inl - at);
}

static int valtype(int c) { return c == 'i' ? 0x7f : c == 'l' ? 0x7e : c == 'f' ? 0x7d : 0x7c; }

static void code(Buf *o, Symb *s) {
	Buf b = {0}, more = {0}, head = {0};
	int runs, nl;
	int start = locals(s, &runs, &nl), at = start;
	nl += strchr(s->sig, '>') - s->sig;
	for (int i = 0; i < s->nrel; i++) {
		Rel *r = &s->rel[i];
		if (r->off > s->code.n || r->off < at) fail("%s: this file is damaged", s->from);
		putn(&b, s->code.p + at, r->off - at);
		at = r->off;
		Symb *t = r->to ? def(r->to) : NULL;
		switch (r->kind) {
		case R_CALL:
			if (t->inl) {
				b.n--; // the call
				inlined(&b, t, &more, nl);
			} else uleb(&b, t->idx);
			break;
		case R_LOCAL: uleb(&b, r->add); break;
		case R_TYPE: uleb(&b, typeidx(r->sig)); break;
		case R_FUNCPTR: sleb(&b, t->tab); break;
		case R_ADDR: sleb(&b, t->addr + r->add); break;
		}
	}
	putn(&b, s->code.p + at, s->code.n - at);
	uleb(&head, runs + more.n);
	int skip = 1;
	while (s->code.p[skip - 1] & 128) skip++;
	putn(&head, s->code.p + skip, start - skip);
	for (int i = 0; i < more.n; i++) {
		put1(&head, 1);
		put1(&head, valtype(more.p[i]));
	}
	uleb(o, head.n + b.n);
	putn(o, head.p, head.n);
	putn(o, b.p, b.n);
	free(head.p);
	free(more.p);
	free(b.p);
}

void linkall(const char *path, bool strip) {
	Symb **h = slot(heap);
	if (*h) { (*h)->kind = S_DATA; (*h)->align = 16; }
	Symb *start = *slot("_start");
	if (!start || start->kind != S_FUNC) fail("no _start: libc.a isn't here");
	use(start);
	for (int i = 0; i < nall; i++) {
		Symb *s = all[i];
		for (int j = 0; j < s->nrel; j++) {
			Rel *r = &s->rel[j];
			if (!r->to) continue;
			Symb *t = def(r->to);
			if (t->kind == S_UNDEF) {
				if (!t->live) {
					t->live = true;
					fprintf(stderr, "c17: %s: %s isn't defined, used in %s\n", s->from, strcmp(t->name, "__main") ? t->name : "main", s->name);
					missing++;
				}
				continue;
			}
			bool fn = r->kind == R_CALL || r->kind == R_FUNCPTR || r->kind == R_FUNCPTR32;
			if (fn != (t->kind != S_DATA)) fail("%s: %s is both a function & data", s->from, t->name);
			if (r->kind == R_CALL && strcmp(r->sig, t->sig))
				fail("%s: %s calls %s as %s, but it's %s in %s", s->from, s->name, t->name, r->sig, t->sig, t->from);
			if (r->kind != R_CALL || !t->inl) use(t);
		}
	}
	if (missing) exit(1);

	int nimp = 0, nfn = 0, ntab = 0;
	for (int i = 0; i < nall; i++)
		if (all[i]->kind == S_IMPORT) all[i]->idx = nimp++;
	nfn = nimp;
	for (int i = 0; i < nall; i++)
		if (all[i]->kind == S_FUNC) all[i]->idx = nfn++;
	for (int i = 0; i < nall; i++)
		for (int j = 0; j < all[i]->nrel; j++) {
			Rel *r = &all[i]->rel[j];
			if (r->kind == R_FUNCPTR || r->kind == R_FUNCPTR32) {
				Symb *t = def(r->to);
				if (!t->tab) t->tab = ++ntab;
			}
			if (r->kind == R_TYPE) typeidx(r->sig);
		}
	// data with values first, then what's all 0
	i64 at = STACK;
	i64 full = at;
	for (int pass = 0; pass < 2; pass++) {
		for (int i = 0; i < nall; i++) {
			Symb *s = all[i];
			if (s->kind != S_DATA || (s->code.n == 0) != pass || !strcmp(s->name, heap)) continue;
			at = (at + s->align - 1) / s->align * s->align;
			s->addr = at;
			at += s->size;
			if (at > 0x7fff0000) fail("the data is too large");
		}
		if (!pass) full = at;
	}
	at = (at + 15) & ~15ll;
	if (*h) (*h)->addr = at;

	Buf o = {0}, b = {0}, names = {0};
	putn(&o, "\0asm\1\0\0\0", 8);
	int tag = typeidx("i>v");
	for (int i = 0; i < nall; i++)
		if (all[i]->kind != S_DATA) typeidx(all[i]->sig);
	uleb(&b, ntypes);
	for (int i = 0; i < ntypes; i++) {
		char *s = types[i], *e = strchr(s, '>');
		put1(&b, 0x60);
		uleb(&b, e - s);
		for (; *s; s++) {
			if (*s == '>') { put1(&b, s[1] != 'v'); if (s[1] == 'v') break; }
			else put1(&b, valtype(*s));
		}
	}
	section(&o, 1, &b);
	uleb(&b, nimp);
	for (int i = 0; i < nall; i++)
		if (all[i]->kind == S_IMPORT) {
			puts1(&b, all[i]->mod);
			puts1(&b, all[i]->field);
			put1(&b, 0);
			uleb(&b, typeidx(all[i]->sig));
		}
	section(&o, 2, &b);
	uleb(&b, nfn - nimp);
	for (int i = 0; i < nall; i++)
		if (all[i]->kind == S_FUNC) uleb(&b, typeidx(all[i]->sig));
	section(&o, 3, &b);
	putn(&b, "\1\x70\0", 3);
	uleb(&b, ntab + 1);
	section(&o, 4, &b);
	putn(&b, "\1\0", 2);
	uleb(&b, at / 65536 + 1);
	section(&o, 5, &b);
	putn(&b, "\1\0", 2);
	uleb(&b, tag);
	section(&o, 13, &b);
	putn(&b, "\1\x7f\1\x41", 4);
	sleb(&b, STACK);
	put1(&b, 0x0b);
	section(&o, 6, &b);
	uleb(&b, 2);
	puts1(&b, "memory");
	putn(&b, "\2\0", 2);
	puts1(&b, "_start");
	put1(&b, 0);
	uleb(&b, start->idx);
	section(&o, 7, &b);
	if (ntab) {
		int *f = mk((ntab + 1) * sizeof *f);
		for (int i = 0; i < nall; i++)
			if (all[i]->tab) f[all[i]->tab] = all[i]->idx;
		putn(&b, "\1\0\x41\1\x0b", 5);
		uleb(&b, ntab);
		for (int i = 1; i <= ntab; i++) uleb(&b, f[i]);
		section(&o, 9, &b);
	}
	uleb(&b, nfn - nimp);
	for (int i = 0; i < nall; i++)
		if (all[i]->kind == S_FUNC) code(&b, all[i]);
	section(&o, 10, &b);
	if (full > STACK) {
		unsigned char *d = mk(full - STACK);
		for (int i = 0; i < nall; i++) {
			Symb *s = all[i];
			if (s->kind != S_DATA || !s->code.n) continue;
			unsigned char *p = d + (s->addr - STACK);
			memcpy(p, s->code.p, s->code.n);
			for (int j = 0; j < s->nrel; j++) {
				Rel *r = &s->rel[j];
				Symb *t = def(r->to);
				unsigned v = r->kind == R_FUNCPTR32 ? t->tab : t->addr + r->add;
				for (int k = 0; k < 4; k++) p[r->off + k] = v >> k * 8;
			}
		}
		putn(&b, "\1\0\x41", 3);
		sleb(&b, STACK);
		put1(&b, 0x0b);
		uleb(&b, full - STACK);
		putn(&b, d, full - STACK);
		section(&o, 11, &b);
	}
	if (!strip) {
		// function names, for traces
		uleb(&names, nfn);
		for (int pass = S_IMPORT; pass; pass = pass == S_IMPORT ? S_FUNC : 0)
			for (int i = 0; i < nall; i++)
				if (all[i]->kind == pass) {
					uleb(&names, all[i]->idx);
					puts1(&names, all[i]->name);
				}
		puts1(&b, "name");
		put1(&b, 1);
		uleb(&b, names.n);
		putn(&b, names.p, names.n);
		section(&o, 0, &b);
	}
	remove(path);
	FILE *f = fopen(path, "wb");
	if (!f || fwrite(o.p, 1, o.n, f) != (size_t)o.n || fclose(f)) fail("%s: can't write it", path);
}
