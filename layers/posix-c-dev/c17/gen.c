// Makes wasm from a function's tree.
// A small struct's value is its leaves, the numbers & pointers in it & its arrays, the last on top, & a small union's is those of its
// largest member. So are its params & results, & its locals when nothing takes their address & it has no union. Another struct's value
// is its address.
// Each function has these locals: its params (first the place for a struct it returns that isn't small, last the
// address of the args for "..."), then fp, its frame in memory, then the rest.
//
// Wasm has no goto, only jumps out of a block or to the start of a loop. So for the gotos above a label a block opens before
// them & ends at the label, & for those below it a loop starts there, which ends with the { } that has the label.
// With other labels, for a jump into a statement, the function is cut into pieces:
//   loop  block.. br_table(pc)  end piece 0  end piece 1 ..  end
// where a jump back sets pc & goes round the loop, & one ahead leaves the block that ends at its piece. A statement with
// such a label inside (lab is set) is made of pieces too. The rest use blocks & loops as they are, & can still jump out of them.
// A label's block or loop can't go past the start of a piece, so then that label starts a piece as well.
// A function is made again when the first time showed how many pieces there are.
//
// setjmp keeps which call of the function it's in & the piece to go on from. longjmp throws its address; the function
// catches that, & when it's its own, runs the statement with setjmp again, which now gives longjmp's value
#include "c17.h"

Unit *unit;
static Symb *cur;
static Buf *out;
static Type *rettype;

// locals: 'i' 'l' 'f' 'd' each, & those free to use again
static char *ltypes;
static bool *wrote;        // whether code so far sets it
static int nloc, cloc, nparam;
static int *freeloc;
static int nfree, cfree;

static int fp, osp;        // the frame, & the stack pointer before it
static bool hasfp, wantfp;
static int framesize, framecur, framemax;
static int sretloc, valoc;

static int depth;          // how many wasm blocks we're in
static int piece, npiece;  // pieces so far, & how many there were the last time
static int loopdepth, piecedepth, pc; // piecedepth: outside the pieces' blocks
static int *where, nwhere, cwhere; // the piece of each label
static int sjid, sjval;    // for setjmp
static int retat;          // where its return is
static bool hassj, sjused;  // sjused: this function calls setjmp

typedef struct { bool flat; int at; } Target; // a label's number when flat, else a depth
static Target tbreak, tcont;

// Output

static void op(int c) { put1(out, c); }
static void op2(int c, i64 v) { put1(out, c); uleb(out, v); }
static void iconst(int v) { put1(out, 0x41); sleb(out, v); }
static void set(int l) { op2(0x21, l); wrote[l] = true; }
static void tee(int l) { op2(0x22, l); wrote[l] = true; }
static void plus(int off) { if (off) { iconst(off); op(0x6a); } }

void addrel(Symb *s, int off, int kind, Symb *to, char *sig, int add) {
	if (s->nrel == s->crel) {
		s->crel = s->crel ? s->crel * 2 : 8;
		Rel *r = mk(s->crel * sizeof *r);
		if (s->nrel) memcpy(r, s->rel, s->nrel * sizeof *r);
		s->rel = r;
	}
	s->rel[s->nrel++] = (Rel){ .off = off, .kind = kind, .to = to, .sig = sig, .add = add };
}
static void rel(int kind, Symb *to, char *sig, int add) { addrel(cur, out->n, kind, to, sig, add); }
static void get(int l) {
	op(0x20);
	uleb(out, l);
}

Symb *newsym(Var *v, int kind) {
	Symb *s = v->symb;
	if (!s) {
		s = v->symb = mk(sizeof *s);
		s->name = v->sym;
		if (v->ty->kind == TY_FUNC) s->ty = v->ty;
		if (unit->n == unit->cap) {
			unit->cap = unit->cap ? unit->cap * 2 : 64;
			Symb **n = mk(unit->cap * sizeof *n);
			if (unit->n) memcpy(n, unit->s, unit->n * sizeof *n);
			unit->s = n;
		}
		unit->s[unit->n++] = s;
	}
	if (kind != S_UNDEF) s->kind = kind;
	s->local = v->stat;
	s->weak = v->weak;
	s->tls = v->tls;
	return s;
}

// The wasm type of a value
char wt(Type *t) {
	switch (t->kind) {
	case TY_VOID: return 'v';
	case TY_LLONG: return 'l';
	case TY_FLOAT: return 'f';
	case TY_DOUBLE: case TY_LDOUBLE: return 'd';
	}
	return 'i';
}
static int vt(char c) { return c == 'i' ? 0x7f : c == 'l' ? 0x7e : c == 'f' ? 0x7d : c == 'd' ? 0x7c : 0x40; }

static int nleaf(Type *t) { return isagg(t) ? t->body->nleaf : 0; }
// How many values t has on the stack, & the type of each & where it is in memory
static int nvals(Type *t) { return t->kind == TY_VOID ? 0 : nleaf(t) ? nleaf(t) : 1; }
static Type *valty(Type *t, int i) { return nleaf(t) ? t->body->leaf[i] : t; }
static int valat(Type *t, int i) { return nleaf(t) ? t->body->leafat[i] : 0; }
// Whether its members share memory, so it can't be in locals
static bool mixed(Type *t) { return isagg(t) && t->body->mixed; }
// A struct that's an address
static bool isbig(Type *t) { return isagg(t) && !nleaf(t); }

static void sigvals(Buf *b, Type *t) { for (int i = 0; i < nvals(t); i++) put1(b, wt(valty(t, i))); }
// A function's signature. One with no prototype has that of the args it's given
char *sigof(Type *f, Node *args) {
	Buf b = {0};
	bool big = isbig(f->base);
	if (big) put1(&b, 'i');
	if (f->old && args) for (Node *a = args; a; a = a->next) sigvals(&b, a->ty);
	else for (Var *p = f->params; p; p = p->pnext) {
		if (!p->ty) put1(&b, 'i');
		else if (f->old && p->ty->kind == TY_FLOAT) put1(&b, 'd');
		else sigvals(&b, p->ty);
	}
	if (f->va) put1(&b, 'i');
	put1(&b, '>');
	if (big || f->base->kind == TY_VOID) put1(&b, 'v');
	else sigvals(&b, f->base);
	put1(&b, 0);
	return (char *)b.p;
}

// Locals

static int newloc(char t) {
	for (int i = nfree - 1; i >= 0; i--)
		if (ltypes[freeloc[i]] == t) {
			int l = freeloc[i];
			freeloc[i] = freeloc[--nfree];
			return l;
		}
	if (nloc == cloc) {
		ltypes = realloc(ltypes, cloc = cloc ? cloc * 2 : 64);
		wrote = realloc(wrote, cloc * sizeof *wrote);
	}
	if (!ltypes || !wrote) fail("out of memory");
	ltypes[nloc] = t;
	wrote[nloc] = false;
	return nloc++;
}
static void freel(int l) {
	if (nfree == cfree) freeloc = realloc(freeloc, (cfree = cfree ? cfree * 2 : 64) * sizeof *freeloc);
	if (!freeloc) fail("out of memory");
	freeloc[nfree++] = l;
}
// The same for all values of a type
static void newlocs(Type *t, int *l) { for (int i = 0; i < nvals(t); i++) l[i] = newloc(wt(valty(t, i))); }
static void freelocs(Type *t, int *l) { for (int i = 0; i < nvals(t); i++) freel(l[i]); }
static void gets(Type *t, int *l) { for (int i = 0; i < nvals(t); i++) get(l[i]); }
// Takes them off the stack, or with want leaves them there too
static void sets(Type *t, int *l, bool want) {
	for (int i = nvals(t) - 1; i > 0; i--) set(l[i]);
	if (!want) { set(l[0]); return; }
	tee(l[0]);
	for (int i = 1; i < nvals(t); i++) get(l[i]);
}
static void drop(Type *t) { for (int i = 0; i < nvals(t); i++) op(0x1a); }

static int frame(int n, int align) {
	hasfp = true;
	framecur = (framecur + align - 1) / align * align;
	int at = framecur;
	framecur += n;
	if (framecur > 1 << 30) fail("a function needs too much stack");
	if (framecur > framemax) framemax = framecur;
	return at;
}
static void frameaddr(int off) {
	hasfp = true;
	get(fp);
	plus(off);
}

// Blocks & jumps

static void open(int c, int type) { op(c); op(type); depth++; }
static void close(void) { op(0x0b); depth--; }

static int newlabel(void) {
	if (nwhere == cwhere) {
		int c = cwhere ? cwhere * 2 : 64;
		where = realloc(where, c * sizeof *where);
		if (!where) fail("out of memory");
		memset(where + cwhere, 0, (c - cwhere) * sizeof *where);
		cwhere = c;
	}
	return nwhere++;
}
// Starts the piece for label l. Code before it goes on into it
static void place(int l) {
	where[l] = ++piece;
	close();
}
// How many blocks to leave for label l's piece, which is ahead. The first time that isn't known
static int ahead(int l) { return npiece ? depth - (piecedepth + npiece - where[l] + 1) : 0; }
// How many blocks a jump to t leaves, or -1 if it's to a piece that isn't ahead
static int leaves(Target t) {
	if (!t.flat) return depth - t.at;
	return where[t.at] > piece ? ahead(t.at) : -1;
}
static void jump(Target t) {
	int n = leaves(t);
	if (n < 0) {
		iconst(where[t.at]);
		set(pc);
		n = depth - loopdepth;
	}
	op2(0x0c, n);
}
// Jumps when the i32 on the stack isn't 0
static void jumpif(Target t) {
	int n = leaves(t);
	if (n < 0) {
		open(0x04, 0x40);
		jump(t);
		close();
	} else op2(0x0d, n);
}
static Target flat(void) { return (Target){ true, newlabel() }; }

// Loads & stores

static void memarg(int size, int off) {
	uleb(out, size == 8 ? 3 : size == 4 ? 2 : size == 2 ? 1 : 0);
	uleb(out, off);
}

// Atomics are only for whole numbers with no sign, so a float is moved to one with its bits, & back
enum { A_LOAD = 0x10, A_STORE = 0x17, A_ADD = 0x1e, A_SUB = 0x25, A_AND = 0x2c, A_OR = 0x33, A_XOR = 0x3a, A_SWAP = 0x41, A_CAS = 0x48 };
static void atom(int c, int n, int off) {
	op(0xfe);
	op(c + (n == 8 ? 1 : n == 4 ? 0 : n + 1));
	memarg(n, off);
}
static Type *rawtype(Type *t) {
	int n = size(t);
	return n == 8 ? &tullong : n == 4 ? &tuint : n == 2 ? &tushort : &tuchar;
}
static void tobits(Type *t) { if (isflo(t)) op(size(t) == 4 ? 0xbc : 0xbd); }

static void conv(Type *f, Type *t);
static void frombits(Type *t) {
	if (isflo(t)) op(size(t) == 4 ? 0xbe : 0xbf);
	else conv(rawtype(t), t);
}

static void load(Type *t, int off) {
	static const unsigned char s[] = { 0x2c, 0x2e }, u[] = { 0x2d, 0x2f };
	int n = size(t);
	if (t->q & Q_ATOMIC) {
		atom(A_LOAD, n, off);
		frombits(t);
		return;
	}
	if (isflo(t)) op(n == 4 ? 0x2a : 0x2b);
	else if (n == 8) op(0x29);
	else if (n == 4) op(0x28);
	else op(t->uns ? u[n - 1] : s[n - 1]);
	memarg(n, off);
}
static void store(Type *t, int off) {
	int n = size(t);
	if (t->q & Q_ATOMIC) {
		tobits(t);
		atom(A_STORE, n, off);
		return;
	}
	if (isflo(t)) op(n == 4 ? 0x38 : 0x39);
	else op(n == 8 ? 0x37 : n == 4 ? 0x36 : n == 2 ? 0x3b : 0x3a);
	memarg(n, off);
}

static void gen(Node *n, bool want);

static void constant(Type *t, i64 v) {
	if (size(t) == 8) { op(0x42); sleb(out, v); }
	else iconst(v);
}

// A bit-field's value from its whole unit, on the stack
static void extract(Mem *m) {
	int bits = size(m->ty) == 8 ? 64 : 32;
	bool l = bits == 64;
	int up = bits - m->width - m->bitoff;
	if (m->ty->uns) {
		if (m->bitoff) { constant(m->ty, m->bitoff); op(l ? 0x88 : 0x76); }
		if (m->width < bits) { constant(m->ty, (1ull << m->width) - 1); op(l ? 0x83 : 0x71); }
	} else {
		if (up) { constant(m->ty, up); op(l ? 0x86 : 0x74); }
		if (bits - m->width) { constant(m->ty, bits - m->width); op(l ? 0x87 : 0x75); }
	}
}

// Stores the value on the stack into a bit-field, below it being the address
static void storebits(Mem *m, int off, bool want) {
	Type *t = m->ty;
	bool l = size(t) == 8;
	int v = newloc(wt(t)), a = newloc('i');
	u64 mask = (m->width == 64 ? 0 : 1ull << m->width) - 1;
	set(v);
	tee(a);
	get(a);
	load(t, off);
	constant(t, ~(mask << m->bitoff));
	op(l ? 0x83 : 0x71);
	get(v);
	constant(t, mask);
	op(l ? 0x83 : 0x71);
	if (m->bitoff) { constant(t, m->bitoff); op(l ? 0x86 : 0x74); }
	op(l ? 0x84 : 0x72);
	store(t, off);
	if (want) {
		Mem low = *m;
		low.bitoff = 0;
		get(v);
		extract(&low);
	}
	freel(v);
	freel(a);
}

// Below this address there's at most the end of a full stack
enum { LOW = 1024 };

static int addr(Node *n);
static void copyto(int d, int off, Node *src, int n);
// How much of the offset pointee gives an index can make up for, so that the address on the stack is that far below
// what's pointed to. An array's own offset isn't part of it, as an index isn't below its start
static int under;
// The same for where a pointer points
static int pointee(Node *p) {
	if (p->k == N_ADDR) {
		int off = addr(p->a);
		under = p->a->ty->kind == TY_ARRAY ? 0 : off;
		return off;
	}
	if (p->k == N_CAST && p->a->ty->kind == TY_PTR) return pointee(p->a);
	if (p->k == N_ADD) {
		Node *i = p->b;
		int off = pointee(p->a);
		if (i->k == N_NUM && i->v >= 0 && i->v < 1 << 24) {
			under += i->v;
			return off + i->v;
		}
		// in p->a[i + 1] what's added goes last, though without it the address can be below p->a.
		// It can't be below 0, unless it's LOW with it
		int k = 0, u = under;
		if (i->k == N_ADD && i->b->k == N_NUM && i->b->v > 0 && i->b->v < LOW) {
			k = i->b->v;
			i = i->a;
		}
		if (u + k >= LOW) {
			plus(off);
			off = u = 0;
		}
		gen(i, true);
		op(0x6a);
		under = u + k;
		return off + k;
	}
	gen(p, true);
	under = 0;
	return 0;
}
// Puts n's address on the stack, less an offset it gives
static int addr(Node *n) {
	switch (n->k) {
	case N_VAR: {
		Var *v = n->var;
		if (v->kind != V_LOCAL) {
			bool fn = v->ty->kind == TY_FUNC;
			rel(fn ? R_FUNCPTR : R_ADDR, newsym(v, S_UNDEF), NULL, 0);
			return 0;
		}
		if (v->byref) { get(v->idx[0]); return 0; }
		hasfp = true;
		get(fp);
		return v->off;
	}
	case N_MEMBER: return addr(n->a) + n->mem->off;
	case N_DEREF: return pointee(n->a);
	case N_COMMA:
		gen(n->a, false);
		return addr(n->b);
	case N_CAST: return addr(n->a);
	}
	if (nleaf(n->ty)) {
		// for an array in it
		int at = frame(size(n->ty), 16);
		copyto(fp, at, n, size(n->ty));
		get(fp);
		return at;
	}
	// the value of a struct
	gen(n, true);
	return 0;
}
static void fulladdr(Node *n) { plus(addr(n)); }

// The local that has what's on the stack, whose code starts at at. It's a new one, unless that code only gets a local
static int held(int at, bool *new) {
	*new = false;
	if (out->p[at] == 0x20) {
		int l = 0, i = at + 1;
		for (int sh = 0;; sh += 7) {
			l |= (out->p[i] & 127) << sh;
			if (out->p[i++] < 128) break;
		}
		if (i == out->n) { out->n = at; return l; }
	}
	*new = true;
	int l = newloc('i');
	set(l);
	return l;
}

// The locals n is in, or NULL if there are none. before does what has to come first
static int *reg(Node *n) {
	int *r;
	switch (n->k) {
	case N_VAR: return n->var->kind == V_LOCAL && !n->var->inmem ? n->var->idx : NULL;
	case N_COMMA: return reg(n->b);
	case N_CAST: return isagg(n->ty) ? reg(n->a) : NULL;
	case N_MEMBER:
		r = reg(n->a);
		if (!r) return NULL;
		for (int i = 0; ; i++) if (valat(n->a->ty, i) == n->mem->off) return r + i;
	}
	return NULL;
}
static void before(Node *n) {
	for (; n->k == N_COMMA || n->k == N_CAST || n->k == N_MEMBER; n = n->k == N_COMMA ? n->b : n->a)
		if (n->k == N_COMMA) gen(n->a, false);
}
// Whether n, a struct or in one, has an address
static bool inmemory(Node *n) {
	switch (n->k) {
	case N_VAR: return !reg(n);
	case N_DEREF: return true;
	case N_COMMA: return inmemory(n->b);
	case N_CAST: return inmemory(n->a);
	// addr puts what a call gives in the frame
	case N_MEMBER: return mixed(n->a->ty) || inmemory(n->a);
	}
	return isbig(n->ty);
}

// Puts small struct n on the stack with local d below each value
static void over(int d, Node *n) {
	int l[MAXLEAF], *r = reg(n);
	before(n);
	while (n->k == N_COMMA || n->k == N_CAST) n = n->k == N_COMMA ? n->b : n->a;
	if (n->k == N_CX) {
		get(d);
		gen(n->a, true);
		get(d);
		gen(n->b, true);
		return;
	}
	if (!r) {
		if (nvals(n->ty) == 1) { get(d); gen(n, true); return; }
		gen(n, true);
		newlocs(n->ty, l);
		sets(n->ty, l, false);
	}
	for (int i = 0; i < nvals(n->ty); i++) { get(d); get((r ? r : l)[i]); }
	if (!r) freelocs(n->ty, l);
}

// Up to this many bytes are copied by loads & stores, as memory.copy takes longer to start
enum { SMALL = 64 };

static void piecemeal(int n, bool st, int off) {
	op(st ? n == 8 ? 0x37 : n == 4 ? 0x36 : n == 2 ? 0x3b : 0x3a : n == 8 ? 0x29 : n == 4 ? 0x28 : n == 2 ? 0x2f : 0x2d);
	op(0); // they may not be aligned
	uleb(out, off);
}
static int part(int left) { return left >= 8 ? 8 : left >= 4 ? 4 : left >= 2 ? 2 : 1; }

// Copies n bytes from src's address to off after what's in local d
static void copyto(int d, int off, Node *src, int n) {
	if (nleaf(src->ty) && !inmemory(src)) {
		over(d, src);
		for (int i = nvals(src->ty) - 1; i >= 0; i--) store(valty(src->ty, i), off + valat(src->ty, i));
		return;
	}
	if (n > SMALL) {
		get(d);
		plus(off);
		fulladdr(src);
		iconst(n);
		op(0xfc); op(10); op(0); op(0);
		return;
	}
	bool new;
	int at = out->n, from = addr(src), s = held(at, &new);
	// all loads are first, as the two may overlap
	for (int i = 0; i < n; i += part(n - i)) {
		get(d);
		get(s);
		piecemeal(part(n - i), false, from + i);
	}
	// the last is on top
	int ends[SMALL / 8 + 3], c = 0;
	for (int i = 0; i < n; i += part(n - i)) ends[c++] = i;
	while (c--) piecemeal(part(n - ends[c]), true, off + ends[c]);
	if (new) freel(s);
}

// The value on the stack from one type to another
static void conv(Type *f, Type *t) {
	if (t->kind == TY_VOID) return;
	char a = wt(f), b = wt(t);
	bool fu = f->uns || f->kind == TY_PTR, tu = t->uns || t->kind == TY_PTR;
	if (t->kind == TY_BOOL) {
		if (f->kind == TY_BOOL) return;
		if (a == 'i') { iconst(0); op(0x47); }
		else if (a == 'l') { op(0x42); op(0); op(0x52); }
		else if (a == 'f') { op(0x43); for (int i = 0; i < 4; i++) op(0); op(0x5c); }
		else { op(0x44); for (int i = 0; i < 8; i++) op(0); op(0x62); }
		return;
	}
	if (isflo(f)) {
		if (a == b) return;
		if (b == 'd') { op(0xbb); return; }
		if (b == 'f') { op(0xb6); return; }
		// the kind that doesn't trap
		op(0xfc);
		op((b == 'l' ? 4 : 0) + (a == 'd' ? 2 : 0) + (tu && size(t) >= 4));
	} else if (isflo(t)) {
		op(b == 'f' ? (a == 'i' ? 0xb2 : 0xb4) + fu : (a == 'i' ? 0xb7 : 0xb9) + fu);
		return;
	} else if (a == 'i' && b == 'l') { op(fu ? 0xad : 0xac); return; }
	else if (a == 'l' && b == 'i') op(0xa7);
	int fs = size(f), ts = size(t);
	if (ts >= 4) return;
	if (!isflo(f) && (fs < ts ? !tu || fu : fs == ts && fu == tu)) return;
	if (tu) { iconst(ts == 1 ? 255 : 65535); op(0x71); }
	else op(ts == 1 ? 0xc0 : 0xc1);
}

static void arith(int k, Type *t) {
	static const unsigned char s[] = { 0x6a, 0x6b, 0x6c, 0x6d, 0x6f, 0x71, 0x72, 0x73, 0x74, 0x75, 0x46, 0x47, 0x48, 0x4c, 0x4a, 0x4e };
	static const unsigned char u[] = { 0x6a, 0x6b, 0x6c, 0x6e, 0x70, 0x71, 0x72, 0x73, 0x74, 0x76, 0x46, 0x47, 0x49, 0x4d, 0x4b, 0x4f };
	static const unsigned char f[] = { 0xa0, 0xa1, 0xa2, 0xa3, 0, 0, 0, 0, 0, 0, 0x61, 0x62, 0x63, 0x65, 0x64, 0x66 };
	int i = k - N_ADD;
	char w = wt(t);
	if (isflo(t)) op(w == 'd' ? f[i] : f[i] - (i < 10 ? 0x0e : 6));
	else {
		int c = (t->uns || t->kind == TY_PTR ? u : s)[i];
		op(w == 'i' ? c : c + (i < 10 ? 0x12 : 0x0b));
	}
}

static void fconst(double v, bool dbl) {
	if (dbl) {
		u64 u;
		memcpy(&u, &v, 8);
		if (v != v) u = 0x7ff8000000000000ull;
		op(0x44);
		for (int i = 0; i < 8; i++) op(u >> i * 8);
	} else {
		float f = v;
		unsigned u;
		memcpy(&u, &f, 4);
		if (v != v) u = 0x7fc00000;
		op(0x43);
		for (int i = 0; i < 4; i++) op(u >> i * 8);
	}
}

static bool iszero(Node *n) { return n->k == N_NUM && !isflo(n->ty) && !n->v; }
static bool iscmp(Node *n) { return n->k >= N_EQ && n->k <= N_GE; }

// What's in !n, n == 0 or n != 0. Turns inv round when that's the opposite
static Node *bare(Node *n, bool *inv) {
	for (;;) {
		if (n->k == N_NOT || (n->k == N_EQ && iszero(n->b))) *inv = !*inv;
		else if (n->k != N_NE || !iszero(n->b)) return n;
		n = n->a;
	}
}
// Puts an i32 on the stack that's 0 when n is false, or with inv when it's true
static void cond(Node *n, bool inv) {
	n = bare(n, &inv);
	// not < is >=, but for a NaN
	if (inv && iscmp(n) && (n->k <= N_NE || !isflo(n->a->ty))) {
		gen(n->a, true);
		gen(n->b, true);
		arith(n->k <= N_NE ? N_EQ + N_NE - n->k : N_LT + N_GE - n->k, n->a->ty);
		return;
	}
	gen(n, true);
	char t = wt(n->ty);
	if (inv && t == 'l') { op(0x50); return; }
	if (t != 'i') conv(n->ty, &tbool);
	if (inv) op(0x45);
}
// The same as 0 or 1
static void logic(Node *n) {
	bool inv = false;
	n = bare(n, &inv);
	cond(n, inv);
	if (!inv && !iscmp(n) && n->k != N_LAND && n->k != N_LOR && wt(n->ty) == 'i' && n->ty->kind != TY_BOOL) {
		iconst(0);
		op(0x47);
	}
}

static void restoresp(void) {
	if (!wantfp) return;
	get(osp);
	op2(0x24, 0);
}

static bool allzero(Node *n) {
	u64 u;
	memcpy(&u, &n->f, 8);
	return n->k == N_NUM && !(isflo(n->ty) ? u : (u64)n->v);
}

// The value of a struct at off after what's in local d
static void loadvals(Type *t, int d, int off) {
	if (isbig(t)) { get(d); plus(off); return; }
	for (int i = 0; i < nvals(t); i++) {
		get(d);
		load(valty(t, i), off + valat(t, i));
	}
}

static void genassign(Node *n, bool want) {
	Node *l = n->a;
	int *r = reg(l);
	if (r) {
		before(l);
		// it's 0 when the function starts. In a block this could run again
		if (!want && !depth && !wrote[*r] && allzero(n->b)) return;
		gen(n->b, true);
		sets(n->ty, r, want);
		return;
	}
	if (isagg(n->ty)) {
		bool new;
		int at = out->n, off = addr(l), d = held(at, &new);
		copyto(d, off, n->b, size(n->ty));
		if (want) loadvals(n->ty, d, off);
		if (new) freel(d);
		return;
	}
	int off = addr(l);
	gen(n->b, true);
	if (l->k == N_MEMBER && l->mem->bit) { storebits(l->mem, off, want); return; }
	if (want) {
		int t = newloc(wt(n->ty));
		tee(t);
		store(l->ty, off);
		get(t);
		freel(t);
	} else store(l->ty, off);
}

// The same for something atomic: one op, or if there's none, a loop till nothing else came in between
static void genatomic(Node *n, bool want) {
	Type *ty = n->ty, *raw = rawtype(ty), *u = size(ty) == 8 ? &tullong : &tuint;
	int k = n->op, sz = size(ty), off = addr(n->a);
	int c = k == N_ASSIGN ? A_SWAP : isflo(n->opty) || ty->kind == TY_BOOL ? 0
		: k == N_ADD ? A_ADD : k == N_SUB ? A_SUB : k == N_AND ? A_AND : k == N_OR ? A_OR : k == N_XOR ? A_XOR : 0;
	if (c) {
		bool again = want && !n->post;
		int b = 0;
		gen(n->b, true);
		if (k == N_ASSIGN) tobits(ty);
		else conv(n->opty, u);
		if (again) tee(b = newloc(wt(u)));
		atom(c, sz, off);
		if (!want) op(0x1a);
		else if (again) {
			get(b);
			arith(k, u);
			conv(u, ty);
			freel(b);
		} else frombits(ty);
		return;
	}
	int a = newloc('i'), b = newloc(wt(n->opty)), old = newloc(wt(raw)), new = newloc(wt(ty));
	set(a);
	gen(n->b, true);
	set(b);
	open(0x03, 0x40);
	get(a);
	get(a);
	atom(A_LOAD, sz, off);
	tee(old);
	get(old);
	frombits(ty);
	conv(ty, n->opty);
	get(b);
	arith(k, n->opty);
	conv(n->opty, ty);
	tee(new);
	tobits(ty);
	atom(A_CAS, sz, off);
	get(old);
	arith(N_NE, raw);
	op2(0x0d, 0);
	close();
	if (want) {
		get(n->post ? old : new);
		if (n->post) frombits(ty);
	}
	freel(a);
	freel(b);
	freel(old);
	freel(new);
}

// a gets c if it's *b, else *b gets a. Gives whether it was
static void gencas(Node *n, bool want) {
	Type *ty = n->c->ty, *raw = rawtype(ty);
	int sz = size(ty), off = addr(n->a);
	int at = newloc('i'), was = newloc(wt(raw)), v = newloc(wt(raw)), ok = newloc('i');
	gen(n->b, true);
	set(at);
	gen(n->c, true);
	tobits(ty);
	set(v);
	get(at);
	load(raw, 0);
	tee(was);
	get(v);
	atom(A_CAS, sz, off);
	tee(v);
	get(was);
	arith(N_EQ, raw);
	tee(ok);
	op(0x45);
	open(0x04, 0x40);
	get(at);
	get(v);
	store(raw, 0);
	close();
	if (want) get(ok);
	freel(at);
	freel(was);
	freel(v);
	freel(ok);
}

static void genopassign(Node *n, bool want) {
	Node *l = n->a;
	Type *ty = n->ty;
	int *in = reg(l);
	if (in) {
		int v = *in;
		before(l);
		if (want && n->post) get(v);
		get(v);
		conv(ty, n->opty);
		gen(n->b, true);
		arith(n->op, n->opty);
		conv(n->opty, ty);
		if (want && !n->post) tee(v);
		else set(v);
		return;
	}
	if (l->ty->q & Q_ATOMIC) { genatomic(n, want); return; }
	Mem *m = l->k == N_MEMBER && l->mem->bit ? l->mem : NULL;
	int a = newloc('i'), r = want ? newloc(wt(ty)) : 0;
	int off = addr(l);
	tee(a);
	get(a);
	load(ty, off);
	if (m) extract(m);
	if (want && n->post) tee(r);
	conv(ty, n->opty);
	gen(n->b, true);
	arith(n->op, n->opty);
	conv(n->opty, ty);
	if (m) {
		storebits(m, off, want && !n->post);
		if (want && n->post) get(r);
	} else {
		if (want && !n->post) tee(r);
		store(ty, off);
		if (want) get(r);
	}
	freel(a);
	if (want) freel(r);
}

static void gencall(Node *n, bool want) {
	Type *f = n->a->ty->base;
	bool big = isbig(n->ty);
	int ret = 0;
	if (big) {
		ret = frame(size(n->ty), 16);
		frameaddr(ret);
	}
	Node *va = NULL;
	Var *p = f->params;
	for (Node *a = n->b; a; a = a->next) {
		if (!p && f->va) { va = a; break; }
		if (p) p = p->pnext;
		if (isbig(a->ty) && a->a->k != N_CALL) {
			// its own copy
			int at = frame(size(a->ty), 16);
			copyto(fp, at, a->a, size(a->ty));
			frameaddr(at);
		} else gen(a->a, true);
	}
	if (f->va) {
		int c = 0, i = 0;
		for (Node *a = va; a; a = a->next) c++;
		if (!c) iconst(0);
		else {
			int at = frame(c * 8, 8);
			for (Node *a = va; a; a = a->next, i++) {
				if (isagg(a->ty)) {
					int s = frame(size(a->ty), 16);
					copyto(fp, s, a->a, size(a->ty));
					get(fp);
					frameaddr(s);
					store(&tint, at + i * 8);
				} else {
					get(fp);
					gen(a->a, true);
					store(a->ty, at + i * 8);
				}
			}
			frameaddr(at);
		}
	}
	char *sig = sigof(f, n->b);
	if (n->a->k == N_ADDR && n->a->a->k == N_VAR) {
		op(0x10);
		rel(R_CALL, newsym(n->a->a->var, S_UNDEF), sig, 0);
	} else {
		gen(n->a, true);
		op(0x11);
		rel(R_TYPE, NULL, sig, 0);
		op(0);
	}
	if (big) { if (want) frameaddr(ret); }
	else if (!want) drop(n->ty);
}

// Puts 0 on the stack for each value of t. A struct that's an address has none
static void zeros(Type *t) {
	if (isbig(t)) return;
	for (int i = 0; i < nvals(t); i++) {
		Type *v = valty(t, i);
		if (isflo(v)) fconst(0, size(v) == 8);
		else constant(v, 0);
	}
}

// Member n of a small struct that has no address
static void picked(Node *n, bool want) {
	Node *s = n;
	int off = 0;
	for (; s->k == N_MEMBER; s = s->a) off += s->mem->off;
	gen(s, want);
	if (!want || nvals(n->ty) == nvals(s->ty)) return;
	// one of two
	if (off == valat(s->ty, 0)) { op(0x1a); return; }
	int l;
	newlocs(n->ty, &l);
	set(l);
	op(0x1a);
	get(l);
	freel(l);
}

// n's value on the stack, or with want false only what it does
static void gen(Node *n, bool want) {
	Type *ty = n->ty;
	switch (n->k) {
	case N_NUM:
		if (!want) return;
		if (isflo(ty)) fconst(n->f, size(ty) == 8);
		else constant(ty, n->v);
		return;
	case N_VAR: case N_DEREF: case N_MEMBER: {
		if (!want && !(ty->q & (Q_VOLATILE | Q_ATOMIC))) {
			if (n->k != N_VAR) gen(n->a, false);
			return;
		}
		int *r = reg(n);
		if (r) {
			before(n);
			if (want) gets(ty, r);
			return;
		}
		if (!inmemory(n)) { picked(n, want); return; }
		int at = out->n, off = addr(n);
		if (nvals(ty) > 1) {
			bool new;
			int d = held(at, &new);
			loadvals(ty, d, off);
			if (new) freel(d);
		} else if (isscalar(ty) || nleaf(ty)) {
			load(valty(ty, 0), off + valat(ty, 0));
			if (n->k == N_MEMBER && n->mem->bit) extract(n->mem);
		} else plus(off);
		if (!want) drop(ty);
		return;
	}
	case N_ADDR:
		if (n->a->k == N_VAR && n->a->var->kind != V_LOCAL) { if (want) addr(n->a); return; }
		fulladdr(n->a);
		if (!want) op(0x1a);
		return;
	case N_CAST:
		if (!n->a) return;
		if (!want || ty->kind == TY_VOID) { gen(n->a, false); return; }
		gen(n->a, true);
		if (!isagg(ty)) conv(n->a->ty, ty);
		return;
	case N_NEG:
		if (!want) { gen(n->a, false); return; }
		if (isflo(ty)) { gen(n->a, true); op(size(ty) == 8 ? 0x9a : 0x8c); return; }
		constant(ty, 0);
		gen(n->a, true);
		arith(N_SUB, ty);
		return;
	case N_NOT:
		if (!want) { gen(n->a, false); return; }
		logic(n);
		return;
	case N_LAND: case N_LOR:
		cond(n->a, !want && n->k == N_LOR);
		if (!want) {
			open(0x04, 0x40);
			gen(n->b, false);
			close();
			return;
		}
		open(0x04, 0x7f);
		if (n->k == N_LOR) iconst(1); else logic(n->b);
		op(0x05);
		if (n->k == N_LOR) logic(n->b); else iconst(0);
		close();
		return;
	case N_COND: {
		// a block has one result at most, so more go in locals
		int l[MAXLEAF];
		if (ty->kind == TY_VOID) want = false;
		bool many = want && nvals(ty) > 1;
		cond(n->a, false);
		if (many) newlocs(ty, l);
		open(0x04, want && !many ? vt(wt(valty(ty, 0))) : 0x40);
		gen(n->b, want);
		if (many) sets(ty, l, false);
		op(0x05);
		gen(n->c, want);
		if (many) sets(ty, l, false);
		close();
		if (many) {
			gets(ty, l);
			freelocs(ty, l);
		}
		return;
	}
	case N_COMMA:
		gen(n->a, false);
		gen(n->b, want);
		return;
	case N_ASSIGN: genassign(n, want); return;
	case N_OPASSIGN: genopassign(n, want); return;
	case N_CAS: gencas(n, want); return;
	case N_CALL: gencall(n, want); return;
	case N_ASM:
		for (Node *a = n->b; a; a = a->next) gen(a->a, true);
		putn(out, n->code->p, n->code->n);
		if (!want && ty->kind != TY_VOID) op(0x1a);
		return;
	case N_VAPTR:
		if (want) get(valoc);
		return;
	case N_ALLOCA:
		hasfp = true;
		op2(0x23, 0);
		gen(n->a, true);
		op(0x6b);
		iconst(-16);
		op(0x71);
		if (want) {
			int t = newloc('i');
			tee(t);
			op2(0x24, 0);
			get(t);
			freel(t);
		} else op2(0x24, 0);
		return;
	case N_SETJMP: {
		// in the buffer: which call, the piece, the value given to longjmp, the stack pointer
		int t = newloc('i');
		sjused = true;
		// not again after longjmp, as in setjmp(envs[n++])
		get(sjval);
		op(0x45);
		open(0x04, 0x40);
		gen(n->a, true);
		tee(t);
		get(sjid);
		store(&tint, 0);
		get(t);
		iconst(piece);
		store(&tint, 4);
		get(t);
		op2(0x23, 0);
		store(&tint, 12);
		close();
		freel(t);
		if (want) get(sjval);
		return;
	}
	case N_CX:
		gen(n->a, want);
		gen(n->b, want);
		return;
	case N_REPEAT:
		open(0x03, 0x40);
		cond(n->a, true);
		op2(0x0d, 0);
		close();
		return;
	case N_ZERO: {
		int *r = reg(n->a);
		if (r) {
			// as in genassign
			int last = r[nvals(n->a->ty) - 1];
			if (!depth && !wrote[*r] && !wrote[last]) return;
			zeros(n->a->ty);
			sets(n->a->ty, r, false);
			return;
		}
		if (n->v > SMALL) {
			fulladdr(n->a);
			iconst(0);
			iconst(n->v);
			op(0xfc); op(11); op(0);
			return;
		}
		bool new;
		int at = out->n, off = addr(n->a), d = held(at, &new);
		for (int i = 0; i < n->v; i += part(n->v - i)) {
			get(d);
			constant(part(n->v - i) == 8 ? &tllong : &tint, 0);
			piecemeal(part(n->v - i), true, off + i);
		}
		if (new) freel(d);
		return;
	}
	case N_COPY: {
		bool new;
		int at = out->n, off = addr(n->a), d = held(at, &new);
		copyto(d, off, n->b, n->v);
		if (new) freel(d);
		return;
	}
	}
	// two operands
	gen(n->a, want);
	if (want && n->k == N_EQ && iszero(n->b)) { op(wt(n->a->ty) == 'l' ? 0x50 : 0x45); return; }
	gen(n->b, want);
	if (want) arith(n->k, n->a->ty);
}

// Labels

static int ncut, ngoto, nseq; // starts of pieces, gotos, & labels & cases so far
static Node *list;            // the { } a statement is right in, or NULL. Not a switch's, as a loop can't go past a case
static bool cutcases, inswitch, again;

// Where a block can open: the in or after of a statement. up is that of the { } around it
typedef struct Slot {
	Node **at;
	int go, cut;              // ngoto & ncut there
	bool past;                // a block that opened before it has ended after it
	struct Slot *up;
} Slot;
static Slot *slot;

static void slotat(Node **at, Slot *up) {
	slot = mk(sizeof *slot);
	slot->at = at;
	slot->go = ngoto;
	slot->cut = ncut;
	slot->up = up;
}

// Gives a label a block or a loop or both, if it can. Else it starts a piece
static bool cutlabel(Node *s) {
	s->blk = s->loop = false;
	if (!s->uses) return false;
	bool back = s->seen < s->uses;
	if (back && (s->noloop || !list)) return true;
	if (s->seen) {
		Slot *e = slot;
		while (e && (e->past || e->cut != ncut || e->go > s->first)) e = e->up;
		if (!e) return true;
		s->blk = true;
		// in front, as its block goes around those that end before it
		s->onext = *e->at;
		*e->at = s;
		for (Slot *x = slot; x != e; x = x->up) x->past = true;
	}
	if (back) {
		s->loop = true;
		s->cuts = ncut;
		s->lnext = list->loops;
		list->loops = s;
		slotat(&s->in, NULL);
	}
	return false;
}

// Chooses which labels get a block, & sets lab
static void plan(Node *s) {
	if (!s) return;
	Slot *was = slot;
	Node *waslist = list;
	bool sw = inswitch;
	int cuts = ncut;
	inswitch = false;
	s->in = s->after = NULL;
	if (s->sj) ncut++;
	switch (s->k) {
	case S_GOTO:
		if (!s->a->seen++) s->a->first = ngoto;
		ngoto++;
		return;
	case S_LABEL: case S_CASE: {
		s->seq = nseq++;
		if (s->k == S_LABEL ? cutlabel(s) : cutcases) {
			ncut++;
			slotat(&s->in, NULL);
		}
		plan(s->a);
		s->lab = ncut != cuts;
		return;
	}
	case S_BLOCK:
		slotat(&s->in, slot);
		list = sw ? NULL : s;
		s->loops = NULL;
		for (Node *x = s->a; x; x = x->next) {
			plan(x);
			if (slot->past || ncut != slot->cut) slotat(&x->after, slot->up);
		}
		for (Node *l = s->loops; l; l = l->lnext)
			if (l->seen != l->uses || l->cuts != ncut) l->noloop = again = true;
		break;
	case S_IF:
		list = NULL;
		slot = NULL;
		plan(s->b);
		slot = NULL;
		plan(s->c);
		break;
	case S_LOOP:
		list = NULL;
		slot = NULL;
		plan(s->b);
		break;
	case S_SWITCH: {
		bool c = cutcases;
		cutcases = s->lab;
		inswitch = true;
		list = NULL;
		slot = NULL;
		plan(s->b);
		inswitch = false;
		cutcases = c;
		// now its cases start pieces too, which can change what's inside
		if (ncut != cuts && !s->lab) again = true;
	}
	}
	if (ncut != cuts) s->lab = true;
	slot = was;
	list = waslist;
}

static void openlabels(Node *l) {
	for (; l; l = l->onext) {
		open(0x02, 0x40);
		l->at = depth;
	}
}

// Statements

static void stmt(Node *s);

// A { }'s locals have their places only in it. With setjmp they keep them, as longjmp can go back into it
static void openvars(Node *s) {
	for (Var *v = s->vars; v; v = v->bnext) if (!v->inmem) newlocs(v->ty, v->idx);
}
static void closevars(Node *s) {
	for (Var *v = s->vars; v; v = v->bnext) if (!v->inmem && !hassj) freelocs(v->ty, v->idx);
}

// Before an expression with setjmp
static void sjstart(Node *s) {
	if (!s->sj) return;
	iconst(0);
	set(sjval);
	place(newlabel());
}

static bool known(Node *c, bool v) { return c && c->k == N_NUM && (isflo(c->ty) ? c->f != 0 : c->v != 0) == v; }

static void genloop(Node *s) {
	Target b = tbreak, c = tcont;
	int sp = -1;
	if (s->vla) {
		sp = newloc('i');
		hasfp = true;
		op2(0x23, 0);
		set(sp);
	}
	bool ever = !s->a || known(s->a, true);
	if (s->lab) {
		Target top = flat();
		tbreak = flat();
		tcont = flat();
		place(top.at);
		if (!s->post && !ever) {
			sjstart(s);
			cond(s->a, true);
			jumpif(tbreak);
		}
		if (s->b) stmt(s->b);
		place(tcont.at);
		if (sp >= 0) { get(sp); op2(0x24, 0); }
		if (s->c) gen(s->c, false);
		if (s->post && !ever) {
			sjstart(s);
			cond(s->a, false);
			jumpif(top);
		} else jump(top);
		place(tbreak.at);
	} else {
		open(0x02, 0x40);
		tbreak = (Target){ false, depth };
		open(0x03, 0x40);
		Target top = { false, depth };
		if (!s->post && !ever) {
			cond(s->a, true);
			jumpif(tbreak);
		}
		if (s->cont) {
			open(0x02, 0x40);
			tcont = (Target){ false, depth };
		}
		if (s->b) stmt(s->b);
		if (s->cont) close();
		if (sp >= 0) { get(sp); op2(0x24, 0); }
		if (s->c) gen(s->c, false);
		if (s->post && !ever) {
			if (!known(s->a, false)) {
				cond(s->a, false);
				jumpif(top);
			}
		} else jump(top);
		close();
		close();
	}
	if (sp >= 0) freel(sp);
	tbreak = b;
	tcont = c;
}

// goes out of as many blocks as to[v - lo] says, or def
static void table(Type *ty, int v, i64 lo, u64 span, const int *to, int def) {
	get(v);
	constant(ty, lo);
	arith(N_SUB, ty);
	if (wt(ty) == 'l') {
		// a larger one must not look small once it's cut to 32 bits
		int t = newloc('l');
		tee(t);
		constant(ty, span);
		op(0x56);
		op2(0x0d, def);
		get(t);
		op(0xa7);
		freel(t);
	}
	op2(0x0e, span + 1);
	for (int j = 0; j <= (int)span; j++) uleb(out, to[j]);
	uleb(out, def);
}

static void genswitch(Node *s) {
	Target b = tbreak;
	Type *ty = s->a->ty;
	int v = newloc(wt(ty)), n = 0;
	i64 lo = 0, hi = 0;
	bool any = false;
	sjstart(s);
	gen(s->a, true);
	set(v);
	for (Node *c = s->cases; c; c = c->cnext, n++) {
		if (c->op) continue;
		if (!any || (ty->uns ? (u64)c->v < (u64)lo : c->v < lo)) lo = c->v;
		if (!any || (ty->uns ? (u64)c->v > (u64)hi : c->v > hi)) hi = c->v;
		any = true;
	}
	u64 span = (u64)hi - (u64)lo;
	bool dense = any && n > 3 && span < (u64)n * 4 + 8;
	if (s->lab) {
		tbreak = flat();
		Target def = tbreak;
		for (Node *c = s->cases; c; c = c->cnext) {
			Target t = flat();
			c->at = t.at;
			if (c->op) def = t;
			else if (!dense) {
				get(v);
				constant(ty, c->v);
				arith(N_EQ, ty);
				jumpif(t);
			}
		}
		if (dense) {
			int *to = malloc((span + 1) * sizeof *to);
			if (!to) fail("out of memory");
			for (int j = 0; j <= (int)span; j++) to[j] = ahead(def.at);
			for (Node *c = s->cases; c; c = c->cnext)
				if (!c->op) to[c->v - lo] = ahead(c->at);
			table(ty, v, lo, span, to, ahead(def.at));
			free(to);
		} else jump(def);
		if (s->b) stmt(s->b);
		place(tbreak.at);
	} else {
		open(0x02, 0x40);
		tbreak = (Target){ false, depth };
		// block i ends at the ith case, or label whose block opens here. That can be in a { } of a case
		bool blk = s->b && s->b->k == S_BLOCK;
		Node *in = blk ? s->b->in : NULL;
		int ends = n, i = 0;
		if (blk) openvars(s->b);
		for (Node *x = in; x; x = x->onext) { x->at = 0; ends++; }
		for (Node *c = s->cases; c; c = c->cnext) {
			c->at = i++;
			for (Node *x = in; x; x = x->onext)
				if (x->seq < c->seq) c->at++; else x->at++;
		}
		// they're from last to first
		for (Node *x = in; x; x = x->onext)
			for (Node *y = x->onext; y; y = y->onext) x->at++;
		for (Node *x = in; x; x = x->onext) x->at = depth + ends - x->at;
		for (int i = 0; i < ends; i++) open(0x02, 0x40);
		int def = ends;
		for (Node *c = s->cases; c; c = c->cnext)
			if (c->op) def = c->at;
		if (dense) {
			int *to = malloc((span + 1) * sizeof *to);
			if (!to) fail("out of memory");
			for (int j = 0; j <= (int)span; j++) to[j] = def;
			for (Node *c = s->cases; c; c = c->cnext)
				if (!c->op) to[c->v - lo] = c->at;
			table(ty, v, lo, span, to, def);
			free(to);
		} else {
			for (Node *c = s->cases; c; c = c->cnext) {
				if (c->op) continue;
				get(v);
				constant(ty, c->v);
				arith(N_EQ, ty);
				op2(0x0d, c->at);
			}
			op2(0x0c, def);
		}
		for (Node *x = blk ? s->b->a : s->b; x; x = blk ? x->next : NULL) {
			Node *y = x;
			for (; y && (y->k == S_CASE || y->k == S_LABEL); y = y->a)
				if (y->k == S_CASE || y->blk) close();
			if (y) stmt(y);
		}
		if (blk) closevars(s->b);
		close();
	}
	freel(v);
	tbreak = b;
}

static void stmt(Node *s) {
	int f = framecur;
	switch (s->k) {
	case S_EXPR:
		sjstart(s);
		gen(s->a, false);
		framecur = f;
		return;
	case S_BLOCK:
		openvars(s);
		openlabels(s->in);
		for (Node *x = s->a; x; x = x->next) {
			stmt(x);
			openlabels(x->after);
		}
		for (Node *l = s->loops; l; l = l->lnext) close();
		closevars(s);
		return;
	case S_IF: {
		if (!s->lab) {
			if (known(s->a, true)) { if (s->b) stmt(s->b); return; }
			if (known(s->a, false)) { if (s->c) stmt(s->c); return; }
			cond(s->a, false);
			framecur = f;
			open(0x04, 0x40);
			if (s->b) stmt(s->b);
			if (s->c) { op(0x05); stmt(s->c); }
			close();
			return;
		}
		Target els = flat(), end = flat();
		sjstart(s);
		cond(s->a, true);
		framecur = f;
		jumpif(els);
		if (s->b) stmt(s->b);
		jump(end);
		place(els.at);
		if (s->c) stmt(s->c);
		place(end.at);
		return;
	}
	case S_LOOP: genloop(s); framecur = f; return;
	case S_SWITCH: genswitch(s); framecur = f; return;
	case S_CASE:
		place(s->at);
		openlabels(s->in);
		if (s->a) stmt(s->a);
		return;
	case S_LABEL:
		if (s->blk) close();
		if (s->loop) {
			open(0x03, 0x40);
			s->at = depth;
			openlabels(s->in);
		} else if (s->uses && !s->blk) {
			if (s->at < 0) s->at = newlabel();
			place(s->at);
			openlabels(s->in);
		}
		if (s->a) stmt(s->a);
		return;
	case S_GOTO: {
		bool flat = !s->a->blk && !s->a->loop;
		if (flat && s->a->at < 0) s->a->at = newlabel();
		jump((Target){ flat, s->a->at });
		return;
	}
	case S_BREAK: jump(tbreak); return;
	case S_CONTINUE: jump(tcont); return;
	case S_RETURN:
		if (s->b) gen(s->b, false);
		sjstart(s);
		if (s->a) {
			if (isbig(rettype)) copyto(sretloc, 0, s->a, size(rettype));
			else gen(s->a, true);
		} else zeros(rettype);
		restoresp();
		retat = out->n;
		op(0x0f);
		framecur = f;
		return;
	}
}

static void body(Var *f, Buf *b, Var *locals, Node *labels) {
	Type *ty = f->ty;
	nloc = nfree = 0;
	depth = piece = nwhere = 0;
	framecur = framemax = 0;
	hasfp = wantfp;
	out = b;
	cur->nrel = 0;
	for (Node *l = labels; l; l = l->cnext) l->at = -1;
	rettype = ty->base;
	if (isbig(rettype)) sretloc = newloc('i');
	for (Var *p = ty->params; p; p = p->pnext) {
		if (ty->old && p->ty->kind == TY_FLOAT) p->idx[0] = newloc('d');
		else newlocs(p->ty, p->idx);
		p->inmem = p->byref = false;
	}
	if (ty->va) valoc = newloc('i');
	nparam = nloc;
	for (int i = 0; i < nparam; i++) wrote[i] = true;
	fp = newloc('i');
	osp = newloc('i');
	// params that need a place in memory, or another type
	for (Var *p = ty->params; p; p = p->pnext) {
		if (isbig(p->ty)) { p->inmem = p->byref = true; continue; }
		bool fl = ty->old && p->ty->kind == TY_FLOAT;
		bool small = ty->old && isint(p->ty) && size(p->ty) < 4;
		if (p->addr || mixed(p->ty)) {
			p->inmem = true;
			p->off = frame(size(p->ty), size(p->ty) >= 16 ? 16 : 8);
			for (int i = 0; i < nvals(p->ty); i++) {
				get(fp);
				get(p->idx[i]);
				if (fl) op(0xb6);
				store(valty(p->ty, i), p->off + valat(p->ty, i));
			}
		} else if (fl) {
			get(p->idx[0]);
			op(0xb6);
			set(p->idx[0] = newloc('f'));
		} else if (small) {
			get(p->idx[0]);
			conv(&tint, p->ty);
			set(p->idx[0]);
		}
	}
	for (Var *v = locals; v; v = v->lnext) {
		v->inmem = v->addr || mixed(v->ty) || !(isscalar(v->ty) || nleaf(v->ty));
		if (v->inmem) {
			int al = v->align > 16 ? v->align : 8;
			if (al > 16) fail("%s: the stack can't have this alignment", v->name ? v->name->s : "a local");
			v->off = frame(size(v->ty), size(v->ty) >= 16 ? 16 : al);
		} else if (!v->inner) newlocs(v->ty, v->idx);
	}
	Node *s = f->body;
	hassj = false;
	if (!s->lab) { stmt(s); goto end; }
	pc = newloc('i');
	sjid = newloc('i');
	sjval = newloc('i');
	Var *idv = name("__sjid")->var;
	hassj = sjused;
	if (hassj) {
		// a number for this call
		Symb *id = newsym(idv, S_UNDEF);
		rel(R_ADDR, id, NULL, 0);
		rel(R_ADDR, id, NULL, 0);
		load(&tint, 0);
		iconst(1);
		op(0x6a);
		tee(sjid);
		store(&tint, 0);
	}
	open(0x03, 0x40);
	loopdepth = depth;
	if (hassj) {
		hasfp = true;
		open(0x02, 0x7f);
		op(0x1f); op(0x40); op(1); op(0); op(0); op(0);
		depth++;
	}
	piecedepth = depth;
	for (int i = 0; i < npiece; i++) open(0x02, 0x40);
	get(pc);
	// 0 is where it starts, piece 1
	op2(0x0e, npiece + 1);
	op(0);
	for (int i = 0; i < npiece; i++) uleb(out, i);
	op(0);
	place(newlabel());
	stmt(s);
	if (hassj) {
		// the end of the function
		zeros(rettype);
		restoresp();
		op(0x0f);
		close();
		op(0x00);
		close();
		int t = newloc('i');
		tee(t);
		load(&tint, 0);
		get(sjid);
		op(0x47);
		open(0x04, 0x40);
		get(t);
		op(0x08); op(0);
		close();
		get(t);
		load(&tint, 8);
		set(sjval);
		get(t);
		load(&tint, 12);
		op2(0x24, 0);
		get(t);
		load(&tint, 4);
		set(pc);
		op2(0x0c, depth - loopdepth);
	}
	close();
end:
	// a return at the end needs no instruction, & without one the linker can put a small function in its callers
	if (!hassj && !depth && retat >= 0 && retat == out->n - 1) {
		out->n--;
		goto done;
	}
	if (hassj) op(0x00);
	else {
		zeros(rettype);
		restoresp();
	}
done:
	op(0x0b);
	framesize = (framemax + 15) & ~15;
}

void genfunc(Var *f, Var *locals, Node *labels) {
	Buf b = {0};
	Symb *s = cur = newsym(f, S_FUNC);
	s->sig = sigof(f->ty, NULL);
	npiece = 0;
	wantfp = sjused = false;
	for (int i = 0; i < cwhere; i++) where[i] = 0;
	do {
		again = cutcases = false;
		ncut = ngoto = nseq = 0;
		slot = NULL;
		list = NULL;
		for (Node *l = labels; l; l = l->cnext) l->seen = 0;
		plan(f->body);
	} while (again);
	for (int i = 0;; i++) {
		b.n = 0;
		retat = -1;
		body(f, &b, locals, labels);
		if (hasfp == wantfp && piece == npiece && hassj == sjused) break;
		if (i == 4) fail("%s: the compiler can't settle its code", f->sym);
		wantfp = hasfp;
		npiece = piece;
	}
	// the types of its locals, then the frame, then the code
	out = &s->code;
	out->n = 0;
	int runs = 0;
	// fp & osp are the only ones, & aren't used
	if (!hasfp && nloc == nparam + 2) nloc = nparam;
	for (int i = nparam; i < nloc; i++)
		if (i == nparam || ltypes[i] != ltypes[i - 1]) runs++;
	uleb(out, runs);
	for (int i = nparam, j; i < nloc; i = j) {
		for (j = i; j < nloc && ltypes[j] == ltypes[i]; j++) ;
		uleb(out, j - i);
		op(vt(ltypes[i]));
	}
	if (hasfp) {
		op2(0x23, 0);
		tee(osp);
		iconst(framesize);
		op(0x6b);
		tee(fp);
		op2(0x24, 0);
	}
	for (int i = 0; i < s->nrel; i++) s->rel[i].off += out->n;
	putn(out, b.p, b.n);
	free(b.p);
	if (!strcmp(f->sym, "main") && !f->stat) {
		// _start calls this, as main can have no params
		static Type ft = { TY_FUNC };
		static Var argc = { .ty = &tint }, argv = { .ty = &tint };
		ft.base = &tint;
		ft.params = &argc;
		argc.pnext = &argv;
		Var *m = mk(sizeof *m);
		m->sym = "__main";
		m->ty = &ft;
		m->kind = V_FUNC;
		Symb *w = cur = newsym(m, S_FUNC);
		out = &w->code;
		uleb(out, 0);
		for (int i = 0; s->sig[i] != '>'; i++) {
			if (i > 1 || s->sig[i] != 'i') fail("main takes (int, char **) or nothing");
			get(i);
		}
		op(0x10);
		rel(R_CALL, s, s->sig, 0);
		if (s->sig[strlen(s->sig) - 1] != 'i') {
			if (s->sig[strlen(s->sig) - 1] != 'v') fail("main gives an int");
			iconst(0);
		}
		op(0x0b);
	}
}
