// Writes objects. ../ld/link.wa has what's in them, & links them
#include "c17.h"

static void puts1(Buf *b, const char *s) {
	if (!s) s = "";
	uleb(b, strlen(s));
	putn(b, s, strlen(s));
}
static void section(Buf *o, int id, Buf *b) {
	put1(o, id);
	uleb(o, b->n);
	putn(o, b->p, b->n);
	b->n = 0;
}

// Func types by number
static char **types;
static int ntypes, ctypes;
static int typeidx(char *sig) {
	for (int i = 0; i < ntypes; i++)
		if (types[i] == sig || !strcmp(types[i], sig)) return i;
	if (ntypes == ctypes) {
		types = realloc(types, (ctypes = ctypes ? ctypes * 2 : 64) * sizeof *types);
		if (!types) fail("out of memory");
	}
	types[ntypes] = sig;
	return ntypes++;
}
static int valtype(int c) { return c == 'i' ? 0x7f : c == 'l' ? 0x7e : c == 'f' ? 0x7d : 0x7c; }

// Funcs from elsewhere. A function with no prototype can be called with other types each time, & has one for each
struct Imp { Imp *next, *all; Symb *s; char *sig; int idx; };
static Imp *imps, **lastimp;
static int nimp;

// sig is NULL when any will do, for its address
static Imp *import(Symb *s, char *sig) {
	for (Imp *i = s->imps; i; i = i->next)
		if (!sig || !strcmp(i->sig, sig)) return i;
	Imp *i = mk(sizeof *i);
	i->s = s;
	i->sig = sig ? sig : s->sig;
	i->next = s->imps;
	s->imps = i;
	i->idx = nimp++;
	*lastimp = i;
	lastimp = &i->all;
	return i;
}
static bool calls(Symb *s, char *sig) { return s->kind == S_FUNC && (s->sig == sig || !strcmp(s->sig, sig)); }

// What a rel is filled in with
static int funcidx(Symb *s, char *sig) { return (sig ? calls(s, sig) : s->kind == S_FUNC) ? nimp + s->idx : import(s, sig)->idx; }

// global.get BASE, i32.const n & i32.add
static void place(Buf *b, int base, int n) {
	put1(b, 0x23);
	put1(b, base);
	put1(b, 0x41);
	sleb(b, n);
	put1(b, 0x6a);
	put1(b, 0x0b);
}

enum { G_SP, G_MEMORY, G_TABLE, NGLOBAL, G_TLS = NGLOBAL };

// Makes an object of u
Buf object(Unit *u) {
	Buf o = {0}, b = {0}, c = {0}, t = {0};
	int nfn = 0, ntab = 0, nbase = NGLOBAL, ndata = 0, nptr = 0, nweak = 0, nexp = 0;
	ntypes = nimp = 0;
	imps = NULL;
	lastimp = &imps;
	for (int i = 0; i < u->n; i++) {
		if (u->s[i]->ty && !u->s[i]->sig) u->s[i]->sig = sigof(u->s[i]->ty, NULL);
		if (u->s[i]->kind == S_FUNC) u->s[i]->idx = nfn++;
		if (u->s[i]->kind == S_DATA && u->s[i]->tls) nbase = G_TLS + 1;
	}
	int nglob = nbase;
	// what it needs from elsewhere, & whose addresses it has
	Symb **datas = mk((u->n + 1) * sizeof *datas), **tab = mk((u->n + 1) * sizeof *tab);
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		// other files can use an import that isn't static
		if (s->kind == S_IMPORT && !s->local) import(s, s->sig);
		if (s->kind != S_FUNC && s->kind != S_DATA) continue;
		for (int j = 0; j < s->nrel; j++) {
			Rel *r = &s->rel[j];
			Symb *to = r->to;
			if (r->kind == R_TYPE) continue;
			if (to->kind == S_UNDEF && to->local) fail("%s is static but isn't defined", to->name);
			if (r->kind == R_CALL) { if (!calls(to, r->sig)) import(to, r->sig); }
			else if (r->kind == R_FUNCPTR || r->kind == R_FUNCPTR32) {
				if (to->kind != S_FUNC) import(to, NULL);
				if (!to->glob) { to->glob = -1; tab[ntab++] = to; }
			} else if (to->kind != S_DATA && !to->glob) {
				to->glob = nglob++;
				datas[ndata++] = to;
			}
		}
	}
	int nundef = ndata, ends[2] = {0}; // of its data, & of its threads' own
	for (int i = 0; i < u->n; i++)
		if (u->s[i]->kind == S_DATA) {
			Symb *s = u->s[i];
			s->glob = nglob++;
			datas[ndata++] = s;
			int *at = &ends[s->tls];
			s->addr = (*at + s->align - 1) / s->align * s->align;
			// each has a place of its own
			*at = s->addr + (s->size ? s->size : 1);
		}
	for (int i = 0; i < ntab; i++) tab[i]->glob = nglob++;

	putn(&o, "\0asm\1\0\0\0", 8);
	// the types go before the rest, but aren't known yet
	puts1(&b, "env");
	puts1(&b, "memory");
	putn(&b, "\2\0", 3);
	puts1(&b, "env");
	puts1(&b, "__indirect_function_table");
	putn(&b, "\1\x70\0", 4);
	puts1(&b, "env");
	puts1(&b, "__longjmp");
	putn(&b, "\4", 2);
	uleb(&b, typeidx("i>v"));
	puts1(&b, "env");
	puts1(&b, "__stack_pointer");
	putn(&b, "\3\x7f\1", 3);
	puts1(&b, "env");
	puts1(&b, "__memory_base");
	putn(&b, "\3\x7f", 3);
	puts1(&b, "env");
	puts1(&b, "__table_base");
	putn(&b, "\3\x7f", 3);
	if (nbase > G_TLS) {
		puts1(&b, "env");
		puts1(&b, "__tls_base");
		putn(&b, "\3\x7f\1", 3);
	}
	for (int i = 0; i < nundef; i++) {
		puts1(&b, "env");
		puts1(&b, datas[i]->name);
		putn(&b, "\3\x7f", 3);
	}
	for (Imp *i = imps; i; i = i->all) {
		bool real = i->s->kind == S_IMPORT;
		puts1(&b, real ? i->s->mod : "env");
		puts1(&b, real ? i->s->field : i->s->name);
		put1(&b, 0);
		uleb(&b, typeidx(i->sig));
	}
	Buf im = b;
	b = (Buf){0};

	// code, with what it refers to filled in
	uleb(&c, nfn);
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		if (s->kind != S_FUNC) continue;
		int from = 0;
		b.n = 0;
		for (int j = 0; j < s->nrel; j++) {
			Rel *r = &s->rel[j];
			putn(&b, s->code.p + from, r->off - from);
			from = r->off;
			switch (r->kind) {
			case R_CALL: uleb(&b, funcidx(r->to, r->sig)); break;
			case R_TYPE: uleb(&b, typeidx(r->sig)); break;
			default: put1(&b, 0x23); uleb(&b, r->to->glob);
			}
		}
		putn(&b, s->code.p + from, s->code.n - from);
		uleb(&c, b.n);
		putn(&c, b.p, b.n);
	}
	b.n = 0;
	uleb(&b, nfn);
	for (int i = 0; i < u->n; i++)
		if (u->s[i]->kind == S_FUNC) uleb(&b, typeidx(u->s[i]->sig));
	Buf fn = b;
	b = (Buf){0};

	uleb(&b, ntypes);
	for (int i = 0; i < ntypes; i++) {
		char *s = types[i], *e = strchr(s, '>');
		put1(&b, 0x60);
		uleb(&b, e - s);
		for (; s < e; s++) put1(&b, valtype(*s));
		if (*++s == 'v') s++;
		uleb(&b, strlen(s));
		for (; *s; s++) put1(&b, valtype(*s));
	}
	section(&o, 1, &b);
	uleb(&b, nimp + nbase + nundef + 3);
	putn(&b, im.p, im.n);
	free(im.p);
	section(&o, 2, &b);
	section(&o, 3, &fn);
	free(fn.p);
	uleb(&b, ndata - nundef + ntab);
	for (int i = nundef; i < ndata; i++) {
		putn(&b, "\x7f", 2);
		place(&b, datas[i]->tls ? G_TLS : G_MEMORY, datas[i]->addr);
	}
	for (int i = 0; i < ntab; i++) {
		putn(&b, "\x7f", 2);
		place(&b, G_TABLE, i);
	}
	section(&o, 6, &b);
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		if (s->local || s->kind == S_UNDEF) continue;
		bool f = s->kind != S_DATA;
		int n = f ? funcidx(s, s->sig) : s->glob;
		puts1(&b, s->name);
		put1(&b, f ? 0 : 3);
		uleb(&b, n);
		nexp++;
		if (s->weak) {
			nweak++;
			put1(&t, f ? 0 : 3);
			uleb(&t, n);
		}
	}
	Buf n = {0};
	uleb(&n, nexp);
	putn(&n, b.p, b.n);
	b.n = 0;
	section(&o, 7, &n);
	if (ntab) {
		putn(&b, "\1\0\x23", 3);
		put1(&b, G_TABLE);
		put1(&b, 0x0b);
		uleb(&b, ntab);
		for (int i = 0; i < ntab; i++) uleb(&b, funcidx(tab[i], NULL));
		section(&o, 9, &b);
	}
	section(&o, 10, &c);
	free(c.p);
	int nseg = 0;
	for (int i = nundef; i < ndata; i++) nseg += datas[i]->code.n != 0;
	uleb(&b, nseg);
	for (int i = nundef; i < ndata; i++) {
		Symb *s = datas[i];
		nptr += s->nrel;
		if (!s->code.n) continue;
		put1(&b, 0);
		place(&b, s->tls ? G_TLS : G_MEMORY, s->addr);
		uleb(&b, s->code.n);
		putn(&b, s->code.p, s->code.n);
	}
	section(&o, 11, &b);

	puts1(&b, "waxlink");
	uleb(&b, ndata - nundef);
	for (int i = nundef; i < ndata; i++) {
		uleb(&b, datas[i]->glob);
		uleb(&b, datas[i]->size);
		uleb(&b, datas[i]->align);
	}
	uleb(&b, nweak);
	putn(&b, t.p, t.n);
	uleb(&b, nptr);
	for (int i = nundef; i < ndata; i++)
		for (int j = 0; j < datas[i]->nrel; j++) {
			Rel *r = &datas[i]->rel[j];
			uleb(&b, datas[i]->glob);
			uleb(&b, r->off);
			uleb(&b, r->to->glob);
			sleb(&b, r->add);
		}
	section(&o, 0, &b);

	// the names of imports & static functions
	t.n = 0;
	int nname = 0;
	for (Imp *i = imps; i; i = i->all)
		if (i->s->kind == S_IMPORT) { uleb(&t, i->idx); puts1(&t, i->s->name); nname++; }
	for (int i = 0; i < u->n; i++) {
		Symb *s = u->s[i];
		if (s->kind == S_FUNC && s->local) { uleb(&t, nimp + s->idx); puts1(&t, s->name); nname++; }
	}
	uleb(&n, nname);
	putn(&n, t.p, t.n);
	puts1(&b, "name");
	put1(&b, 1);
	uleb(&b, n.n);
	putn(&b, n.p, n.n);
	section(&o, 0, &b);
	free(b.p);
	free(t.p);
	free(n.p);
	return o;
}

void writefile(const char *path, const void *p, int n) {
	remove(path);
	FILE *f = fopen(path, "wb");
	if (!f || fwrite(p, 1, n, f) != (size_t)n || fclose(f)) fail("%s: can't write it", path);
}
