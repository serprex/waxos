%{
// The parser. It checks types & builds a tree for each function, folding constants on the way.
// Things at file scope go straight to the unit
#include "c17.h"
#include "y.tab.h"
#include "../libc/cx.h"

Type tvoid = { TY_VOID }, tbool = { TY_BOOL, .uns = true }, tchar = { TY_CHAR, .plain = true }, tschar = { TY_CHAR },
	tuchar = { TY_CHAR, .uns = true }, tshort = { TY_SHORT }, tushort = { TY_SHORT, .uns = true }, tint = { TY_INT },
	tuint = { TY_INT, .uns = true }, tlong = { TY_LONG }, tulong = { TY_LONG, .uns = true }, tllong = { TY_LLONG },
	tullong = { TY_LLONG, .uns = true }, tfloat = { TY_FLOAT }, tdouble = { TY_DOUBLE }, tldouble = { TY_LDOUBLE };

static Tok *tok;        // the last one read
static Var *scope;      // what's declared in this scope, by snext
static int depth;
static Var *locals, *curfn;
static Type *proto;     // curfn's, from before it was defined
static Node *labels;    // S_LABEL nodes, by cnext
static Node *gotos;
static Node *curswitch, *curloop;
static bool sawsj;
static int nanon, nvla;

// A tag's binding, to put back at the end of its scope
typedef struct TagUse { struct TagUse *next; Name *name; Type *was; int depth; } TagUse;
static TagUse *tags;

static void syntax(int state);
#define YYSYNTAX syntax
extern int yychar;      // the token yacc has read but not used yet

// Types

bool isint(Type *t) { return t->kind >= TY_BOOL && t->kind <= TY_LLONG; }
bool isflo(Type *t) { return t->kind >= TY_FLOAT && t->kind <= TY_LDOUBLE; }
bool isagg(Type *t) { return t->kind == TY_STRUCT || t->kind == TY_UNION; }
static bool isnum(Type *t) { return t->kind >= TY_BOOL && t->kind <= TY_LDOUBLE; }
static bool isarr(Type *t) { return t->kind == TY_ARRAY || t->kind == TY_VLA; }
static bool isptr(Type *t) { return t->kind == TY_PTR; }
bool isscalar(Type *t) { return isnum(t) || isptr(t); }
// A complex number is a struct of its two parts
static bool iscx(Type *t) { return isagg(t) && t->body->cx; }
static bool isarith(Type *t) { return isnum(t) || iscx(t); }
static Type *part(Type *t) { return iscx(t) ? t->body->cx : t; }

static Type *newtype(int kind, Type *base) {
	Type *t = mk(sizeof *t);
	t->kind = kind;
	t->base = base;
	return t;
}
static Type *ptrto(Type *t) { return newtype(TY_PTR, t); }
Type *arrayof(Type *b, int n) {
	Type *t = newtype(TY_ARRAY, b);
	t->len = n;
	return t;
}
// t with these qualifiers & no others. An array's go to what it holds
static Type *qual(Type *t, int q) {
	if (t->q == q) return t;
	Type *n = mk(sizeof *n);
	*n = *t;
	if (isarr(t)) n->base = qual(t->base, q);
	else n->q = q;
	return n;
}

static bool complete(Type *t) {
	if (t->kind == TY_ARRAY) return t->len >= 0 && complete(t->base);
	if (isagg(t)) return t->body->done;
	return t->kind != TY_VOID && t->kind != TY_FUNC;
}

int size(Type *t) {
	switch (t->kind) {
	case TY_BOOL: case TY_CHAR: return 1;
	case TY_SHORT: return 2;
	case TY_INT: case TY_LONG: case TY_FLOAT: case TY_PTR: return 4;
	case TY_LLONG: case TY_DOUBLE: case TY_LDOUBLE: return 8;
	case TY_ARRAY:
		if (t->len >= 0) {
			i64 n = (i64)size(t->base) * t->len;
			if (n > 0x7fffffff) die(tok, "array is too large");
			return n;
		}
		break;
	case TY_STRUCT: case TY_UNION:
		if (t->body->done) return t->body->size;
		die(tok, "struct %s isn't complete", t->body->name ? t->body->name->s : "");
	}
	die(tok, "this type has no size");
}

static int alignof1(Type *t) {
	if (isarr(t)) return alignof1(t->base);
	if (isagg(t)) return t->body->align;
	return size(t);
}

// Whether a & b are compatible, without looking at their qualifiers when top is set
static bool same(Type *a, Type *b, bool top) {
	if (a == b) return true;
	if (!top && a->q != b->q) return false;
	if (a->kind == TY_VLA || b->kind == TY_VLA) return isarr(a) && isarr(b) && same(a->base, b->base, false);
	if (a->kind != b->kind || a->uns != b->uns || a->plain != b->plain) return false;
	switch (a->kind) {
	case TY_PTR: return same(a->base, b->base, false);
	case TY_ARRAY: return (a->len == b->len || a->len < 0 || b->len < 0) && same(a->base, b->base, false);
	case TY_STRUCT: case TY_UNION: return a->body == b->body;
	case TY_FUNC:
		if (!same(a->base, b->base, true)) return false;
		if (a->old || b->old) return true;
		if (a->va != b->va) return false;
		Var *p = a->params, *q = b->params;
		for (; p && q; p = p->pnext, q = q->pnext)
			if (!same(p->ty, q->ty, true)) return false;
		return !p && !q;
	}
	return true;
}

static Type *promote(Type *t) {
	if (isint(t) && t->kind < TY_INT) return &tint;
	return qual(t, 0);
}

// Finds the leaves of a struct or union, if it's a small one. A union has those of its largest member, the first if there are more.
// libffi's users describe unions like that too
static void findleaves(Body *b, bool uni) {
	int n = 0, bytes = 0;
	Mem *most = b->mem;
	if (uni) for (Mem *m = b->mem; m; m = m->next) if (size(m->ty) > size(most->ty)) most = m;
	b->mixed = uni && b->mem && b->mem->next;
	for (Mem *m = most; m; m = uni ? NULL : m->next) {
		Type *t = m->ty;
		int len = 1;
		for (; t->kind == TY_ARRAY; t = t->base) {
			if (t->len < 1 || t->len > MAXLEAF) return;
			len *= t->len;
		}
		int c = isscalar(t) ? 1 : isagg(t) ? t->body->nleaf : 0;
		if (!c || m->bit || n + c * len > MAXLEAF) return;
		if (isagg(t) && t->body->mixed) b->mixed = true;
		for (int i = 0; i < c * len; i++, n++) {
			b->leaf[n] = isagg(t) ? t->body->leaf[i % c] : t;
			b->leafat[n] = m->off + i / c * size(t) + (isagg(t) ? t->body->leafat[i % c] : 0);
			bytes += size(b->leaf[n]);
		}
	}
	// other members may have something where this one has a gap
	if (uni && b->mem->next && bytes != size(most->ty)) return;
	b->nleaf = n;
}

// The complex type with parts of type p
static Type *cxof(Type *p) {
	static Type types[3];
	Type *t = &types[p->kind - TY_FLOAT];
	if (t->body) return t;
	Body *b = mk(sizeof *b);
	Mem *re = mk(sizeof *re), *im = mk(sizeof *im);
	re->ty = im->ty = b->cx = p;
	re->align = im->align = im->off = b->align = size(p);
	re->next = im;
	b->mem = re;
	b->size = size(p) * 2;
	b->done = true;
	findleaves(b, false);
	t->kind = TY_STRUCT;
	t->body = b;
	return t;
}

static Type *common(Type *a, Type *b) {
	if (iscx(a) || iscx(b)) return cxof(common(part(a), part(b)));
	if (isflo(a) || isflo(b)) {
		int k = a->kind > b->kind ? a->kind : b->kind;
		return k == TY_LDOUBLE ? &tldouble : k == TY_DOUBLE ? &tdouble : &tfloat;
	}
	a = promote(a);
	b = promote(b);
	if (a->kind == b->kind) return a->uns ? a : b;
	Type *hi = a->kind > b->kind ? a : b, *lo = hi == a ? b : a;
	if (hi->uns || !lo->uns || size(hi) > size(lo)) return hi;
	return &tulong; // a long can't hold all an unsigned int can
}

// Nodes

static Node *node(int k, Type *ty, Tok *t) {
	Node *n = mk(sizeof *n);
	n->k = k;
	n->ty = ty;
	n->tok = t;
	return n;
}

// v as ty holds it
static i64 fit(Type *ty, i64 v) {
	switch (ty->kind) {
	case TY_BOOL: return v != 0;
	case TY_CHAR: return ty->uns ? (i64)(unsigned char)v : (i64)(signed char)v;
	case TY_SHORT: return ty->uns ? (i64)(unsigned short)v : (i64)(short)v;
	case TY_LLONG: return v;
	}
	return ty->uns || ty->kind == TY_PTR ? (i64)(unsigned)v : (i64)(int)v;
}

static Node *num(i64 v, Type *ty, Tok *t) {
	Node *n = node(N_NUM, ty, t);
	n->v = fit(ty, v);
	return n;
}
static Node *flo(double f, Type *ty, Tok *t) {
	Node *n = node(N_NUM, ty, t);
	n->f = ty->kind == TY_FLOAT ? (float)f : f;
	return n;
}
static bool isk(Node *n) { return n->k == N_NUM; }
static bool truth(Node *n) { return isflo(n->ty) ? n->f != 0 : n->v != 0; }
static bool isnull(Node *n) { return isk(n) && n->v == 0 && (isint(n->ty) || (isptr(n->ty) && n->ty->base->kind == TY_VOID && !n->ty->base->q)); }

static Node *cxcast(Node *n, Type *ty);
static Node *cast(Node *n, Type *ty) {
	Type *f = n->ty;
	if (iscx(f) || iscx(ty)) return cxcast(n, ty);
	if (isk(n) && isscalar(ty)) {
		if (isflo(ty)) return flo(isflo(f) ? n->f : f->kind == TY_LLONG && f->uns ? (double)(u64)n->v : (double)n->v, ty, n->tok);
		if (!isflo(f)) return num(n->v, ty, n->tok);
		if (ty->kind == TY_BOOL) return num(n->f != 0, ty, n->tok);
		// as the wasm does: what's out of range becomes the nearest there is
		double d = n->f;
		i64 v;
		if (d != d) v = 0;
		else if (ty->kind == TY_LLONG) {
			if (ty->uns) v = d <= 0 ? 0 : d >= 18446744073709551616.0 ? -1 : (i64)(u64)d;
			else v = d >= 9223372036854775808.0 ? 0x7fffffffffffffffll : d < -9223372036854775808.0 ? -0x7fffffffffffffffll - 1 : (i64)d;
		} else if (ty->uns && size(ty) == 4) v = d <= 0 ? 0 : d >= 4294967296.0 ? 0xffffffffll : (i64)d;
		else v = d >= 2147483648.0 ? 2147483647 : d < -2147483648.0 ? -2147483647 - 1 : (i64)d;
		return num(v, ty, n->tok);
	}
	if (n->k != N_NUM && f->kind == ty->kind && f->uns == ty->uns && f->kind != TY_PTR && !isagg(f) && f->q == ty->q) return n;
	Node *c = node(N_CAST, ty, n->tok);
	c->a = n;
	return c;
}

static Node *tovoid(Node *n) {
	Node *c = node(N_CAST, &tvoid, n->tok);
	c->a = n;
	return c;
}

static Node *fold(int k, Type *ty, Node *a, Node *b) {
	Tok *t = a->tok;
	if (isflo(a->ty)) {
		double x = a->f, y = b->f;
		switch (k) {
		case N_ADD: return flo(x + y, ty, t);
		case N_SUB: return flo(x - y, ty, t);
		case N_MUL: return flo(x * y, ty, t);
		case N_DIV: return flo(x / y, ty, t);
		case N_EQ: return num(x == y, ty, t);
		case N_NE: return num(x != y, ty, t);
		case N_LT: return num(x < y, ty, t);
		case N_LE: return num(x <= y, ty, t);
		case N_GT: return num(x > y, ty, t);
		case N_GE: return num(x >= y, ty, t);
		}
		return NULL;
	}
	bool u = a->ty->uns || isptr(a->ty);
	i64 x = a->v, y = b->v;
	u64 ux = x, uy = y;
	int bits = size(a->ty) * 8;
	int c = u ? (ux > uy) - (ux < uy) : (x > y) - (x < y);
	switch (k) {
	case N_ADD: return num(ux + uy, ty, t);
	case N_SUB: return num(ux - uy, ty, t);
	case N_MUL: return num(ux * uy, ty, t);
	case N_DIV: case N_MOD:
		if (!y) return NULL;
		if (u) return num(k == N_DIV ? ux / uy : ux % uy, ty, t);
		if (y == -1) return num(k == N_DIV ? -ux : 0, ty, t);
		return num(k == N_DIV ? x / y : x % y, ty, t);
	case N_AND: return num(x & y, ty, t);
	case N_OR: return num(x | y, ty, t);
	case N_XOR: return num(x ^ y, ty, t);
	case N_SHL: return num(ux << (y & (bits - 1)), ty, t);
	case N_SHR: return num(u ? (i64)(ux >> (y & (bits - 1))) : x >> (y & (bits - 1)), ty, t);
	case N_EQ: return num(c == 0, ty, t);
	case N_NE: return num(c != 0, ty, t);
	case N_LT: return num(c < 0, ty, t);
	case N_LE: return num(c <= 0, ty, t);
	case N_GT: return num(c > 0, ty, t);
	case N_GE: return num(c >= 0, ty, t);
	}
	return NULL;
}

// a k b, when both have been converted already
static Node *bin(int k, Type *ty, Node *a, Node *b) {
	if (isk(a) && isk(b)) {
		Node *n = fold(k, ty, a, b);
		if (n) return n;
	}
	if (k == N_ADD && isk(b) && !isflo(ty)) {
		if (!b->v) return a->ty == ty ? a : cast(a, ty);
		// (x + 1) + 2
		if (a->k == N_ADD && isk(a->b) && size(a->ty) == 4) return bin(N_ADD, ty, a->a, num(a->b->v + b->v, &tint, b->tok));
	}
	Node *n = node(k, ty, a->tok);
	n->a = a;
	n->b = b;
	return n;
}

static Node *varnode(Var *v, Tok *t) {
	Node *n = node(N_VAR, v->ty, t);
	n->var = v;
	return n;
}

static Node *deref(Node *p, Tok *t) {
	Node *n = node(N_DEREF, p->ty->base, t);
	n->a = p;
	return n;
}

static Node *addrof(Node *n, Type *ty) {
	// constants, for offsetof
	int off = 0;
	Node *r = n;
	for (; r->k == N_MEMBER; r = r->a) off += r->mem->off;
	if (r->k == N_DEREF) {
		Node *p = cast(r->a, ty);
		return off ? bin(N_ADD, ty, p, num(off, &tint, n->tok)) : p;
	}
	// a compound literal's variable comes after what sets it
	while (r->k == N_COMMA || r->k == N_MEMBER) r = r->k == N_COMMA ? r->b : r->a;
	if (r->k == N_VAR) r->var->addr = true;
	Node *a = node(N_ADDR, ty, n->tok);
	a->a = n;
	return a;
}

// n as a value: arrays & functions become pointers
static Node *lockedcopy(Node *n);
static Node *rval(Node *n) {
	if (isarr(n->ty)) return addrof(n, ptrto(n->ty->base));
	if (n->ty->kind == TY_FUNC) return addrof(n, ptrto(n->ty));
	return isagg(n->ty) && n->ty->q & Q_ATOMIC ? lockedcopy(n) : n;
}

static bool islval(Node *n) {
	if (n->k == N_MEMBER) return islval(n->a);
	if (n->k == N_COMMA) return n->v; // a compound literal
	return n->k == N_VAR || n->k == N_DEREF;
}

static Node *comma(Node *a, Node *b) {
	if (!a) return b;
	Node *n = node(N_COMMA, b->ty, a->tok);
	n->a = a;
	n->b = b;
	return n;
}

static Var *newvar(Name *n, Type *ty, int kind) {
	Var *v = mk(sizeof *v);
	v->name = n;
	v->ty = ty;
	v->kind = kind;
	return v;
}

static Var *newlocal(Name *n, Type *ty) {
	Var *v = newvar(n, ty, V_LOCAL);
	v->lnext = locals;
	locals = v;
	return v;
}

static Node *sizenode(Type *t, Tok *at) {
	if (t->kind == TY_VLA) {
		if (!t->vsize) die(at, "the size of this array isn't known here");
		return varnode(t->vsize, at);
	}
	return num(size(t), &tulong, at);
}

// p + i, or p - i, for a pointer p
static Node *ptradd(Node *p, Node *i, int k) {
	if (p->ty->base->kind != TY_VOID && p->ty->base->kind != TY_FUNC && p->ty->base->kind != TY_VLA) size(p->ty->base);
	Node *s = p->ty->base->kind == TY_VOID || p->ty->base->kind == TY_FUNC ? num(1, &tint, p->tok) : cast(sizenode(p->ty->base, p->tok), &tint);
	i = cast(i, &tint);
	// (x + 1) * 4 as x * 4 + 4, for gen.c to put the 4 in a load
	Node *x = i->k == N_CAST && isint(i->a->ty) && size(i->a->ty) == 4 ? i->a : i, *more = NULL;
	if (isk(s) && x->k == N_ADD && isk(x->b)) {
		more = num(x->b->v * s->v, &tint, i->tok);
		i = cast(x->a, &tint);
	}
	i = isk(s) && s->v == 1 ? i : bin(N_MUL, &tint, i, s);
	if (more) i = bin(N_ADD, &tint, i, more);
	if (k == N_SUB && isk(i)) { k = N_ADD; i = num(-i->v, &tint, i->tok); }
	return bin(k, qual(p->ty, 0), p, i);
}

static void badop(Tok *t) { die(t, "'%s' can't take values of these types", t->s); }

static Node *cxbinary(int k, Node *a, Node *b, Tok *t);
static Node *binary(int k, Node *a, Node *b, Tok *t) {
	a = rval(a);
	b = rval(b);
	if (iscx(a->ty) || iscx(b->ty)) return cxbinary(k, a, b, t);
	if (k >= N_EQ && k <= N_GE) {
		if (isptr(a->ty) || isptr(b->ty)) {
			if (!isscalar(a->ty) || !isscalar(b->ty) || isflo(a->ty) || isflo(b->ty)) badop(t);
			if (isptr(a->ty) != isptr(b->ty)) {
				if (!isnull(a) && !isnull(b)) warn(t, "comparing a pointer with a number");
			} else if (!same(a->ty->base, b->ty->base, true) && a->ty->base->kind != TY_VOID && b->ty->base->kind != TY_VOID)
				warn(t, "comparing pointers to different types");
			return bin(k, &tint, cast(a, &tuint), cast(b, &tuint));
		}
		if (!isnum(a->ty) || !isnum(b->ty)) badop(t);
		Type *c = common(a->ty, b->ty);
		return bin(k, &tint, cast(a, c), cast(b, c));
	}
	if (k == N_ADD && isint(a->ty) && isptr(b->ty)) { Node *x = a; a = b; b = x; }
	if ((k == N_ADD || k == N_SUB) && isptr(a->ty)) {
		if (isint(b->ty)) return ptradd(a, b, k);
		if (k == N_SUB && isptr(b->ty)) {
			if (!same(a->ty->base, b->ty->base, true)) warn(t, "pointers to different types");
			Node *d = bin(N_SUB, &tint, cast(a, &tint), cast(b, &tint));
			Node *s = a->ty->base->kind == TY_VOID ? num(1, &tint, t) : cast(sizenode(a->ty->base, t), &tint);
			if (isk(s) && s->v == 1) return d;
			if (isk(s) && !s->v) die(t, "pointers to something with no size");
			return bin(N_DIV, &tint, d, s);
		}
	}
	if (!isnum(a->ty) || !isnum(b->ty)) badop(t);
	if (k == N_SHL || k == N_SHR) {
		if (!isint(a->ty) || !isint(b->ty)) badop(t);
		Type *c = promote(a->ty);
		return bin(k, c, cast(a, c), cast(b, c));
	}
	Type *c = common(a->ty, b->ty);
	if (isflo(c) && (k == N_MOD || k == N_AND || k == N_OR || k == N_XOR)) badop(t);
	return bin(k, c, cast(a, c), cast(b, c));
}

// n converted to ty as assignment does
static Node *convert(Node *n, Type *ty, Tok *at) {
	n = rval(n);
	Type *f = n->ty;
	if ((iscx(ty) && isarith(f)) || (iscx(f) && isarith(ty))) return cast(n, qual(ty, 0));
	if (isagg(ty) || isagg(f)) {
		if (!isagg(ty) || !isagg(f) || ty->body != f->body) die(at, "can't convert between these types");
		return n;
	}
	if (f->kind == TY_VOID || ty->kind == TY_VOID) die(at, "void has no value");
	if (isptr(ty) && isptr(f)) {
		Type *a = ty->base, *b = f->base;
		bool atomic = (a->q ^ b->q) & Q_ATOMIC;
		if (isnull(n)) ;
		else if ((atomic || !same(a, b, true)) && a->kind != TY_VOID && b->kind != TY_VOID) {
			// char & unsigned char are mixed a lot, so only others are told of
			if (atomic || a->kind != TY_CHAR || b->kind != TY_CHAR) warn(at, "pointer to a different type");
		} else if (b->q & ~a->q & (Q_CONST | Q_VOLATILE)) warn(at, "this drops const or volatile");
	} else if (isptr(ty)) {
		if (isflo(f)) die(at, "a float can't be a pointer");
		if (!isnull(n)) warn(at, "pointer made from a number");
	} else if (isptr(f)) {
		if (isflo(ty)) die(at, "a pointer can't be a float");
		if (ty->kind != TY_BOOL) warn(at, "number made from a pointer");
	}
	return cast(n, qual(ty, 0));
}

static Node *scalar(Node *n) {
	n = rval(n);
	if (!isscalar(n->ty)) die(n->tok, "number or pointer expected");
	return n;
}

// n as what's true or not
static Node *test(Node *n) {
	n = rval(n);
	return iscx(n->ty) ? cast(n, &tbool) : scalar(n);
}

static Node *plainassign(Node *l, Node *r, Tok *t) {
	Node *n = node(N_ASSIGN, qual(l->ty, 0), t);
	n->a = l;
	n->b = r;
	return n;
}

// A function of libc's that code needs without naming it. It takes n args: a first & then rest
static Var *libfuncs;
static Var *libfunc(char *func, Type *ret, Type *first, Type *rest, int n) {
	Var *f = libfuncs;
	while (f && strcmp(f->sym, func)) f = f->lnext;
	if (f) return f;
	Type *ty = newtype(TY_FUNC, ret);
	while (n--) {
		Var *p = newvar(NULL, n ? rest : first, V_LOCAL);
		p->pnext = ty->params;
		ty->params = p;
	}
	f = newvar(NULL, ty, V_FUNC);
	f->sym = func;
	f->lnext = libfuncs;
	return libfuncs = f;
}

// What's done to an atomic struct or union is done by libc's atomic.c, with a lock. a, b & c are what its func gets the
// addresses of. c can be NULL
static Node *locked(char *func, Type *ret, Node *a, Node *b, Node *c, Tok *t) {
	Var *f = libfunc(func, ret, &tint, ptrto(&tvoid), c ? 4 : 3);
	Node *n = node(N_CALL, ret, t), **end = &n->b;
	n->a = rval(varnode(f, t));
	Node *args[] = { num(size(a->ty), &tint, t), addrof(a, ptrto(&tvoid)), addrof(b, ptrto(&tvoid)), c ? addrof(c, ptrto(&tvoid)) : NULL };
	for (int i = 0; i < 4 && args[i]; i++) {
		*end = node(N_CAST, args[i]->ty, t);
		(*end)->a = args[i];
		end = &(*end)->next;
	}
	return n;
}
static Node *lockedcopy(Node *n) {
	Var *v = newlocal(NULL, qual(n->ty, 0));
	return comma(locked("__atomic_copy", &tvoid, varnode(v, n->tok), n, NULL, n->tok), varnode(v, n->tok));
}
// A new local with r's value, set in *set
static Var *kept(Node *r, Node **set) {
	Var *v = newlocal(NULL, qual(r->ty, 0));
	*set = tovoid(plainassign(varnode(v, r->tok), r, r->tok));
	return v;
}

static Node *assign(Node *l, Node *r, Tok *t) {
	if (!isagg(l->ty) || !(l->ty->q & Q_ATOMIC)) return plainassign(l, r, t);
	Node *set;
	Var *v = kept(r, &set);
	return comma(comma(set, locked("__atomic_copy", &tvoid, l, varnode(v, t), NULL, t)), varnode(v, t));
}

static bool hasconst(Type *t) {
	if (t->q & Q_CONST) return true;
	if (isagg(t))
		for (Mem *m = t->body->mem; m; m = m->next)
			if (hasconst(m->ty)) return true;
	return false;
}

static void canset(Node *l, Tok *t) {
	if (!islval(l)) die(t, "this can't be assigned to");
	if (isarr(l->ty) || l->ty->kind == TY_FUNC) die(t, "arrays can't be assigned to");
	if (hasconst(l->ty)) die(t, "assigning to something const");
}

static Node *cxassign(int k, Node *l, Node *r, Tok *t);
static Node *opassign(int k, Node *l, Node *r, Tok *t, bool post) {
	canset(l, t);
	r = rval(r);
	if (k != N_ASSIGN && (iscx(l->ty) || iscx(r->ty))) return cxassign(k, l, r, t);
	Node *n = node(N_OPASSIGN, qual(l->ty, 0), t);
	n->op = k;
	n->a = l;
	n->post = post;
	if (k == N_ASSIGN) {
		n->opty = n->ty;
		n->b = convert(r, l->ty, t);
		return n;
	}
	if (isptr(l->ty)) {
		if ((k != N_ADD && k != N_SUB) || !isint(r->ty)) badop(t);
		Node *x = ptradd(num(0, l->ty, t), r, k);
		// ptradd gives 0 + i or 0 - i, where i is in bytes
		n->op = x->k == N_SUB ? N_SUB : N_ADD;
		n->b = isk(x) ? num(x->v, &tint, t) : x->k == N_CAST ? x->a : x->b;
		n->opty = &tint;
		return n;
	}
	if (!isnum(l->ty) || !isnum(r->ty)) badop(t);
	bool sh = k == N_SHL || k == N_SHR;
	n->opty = sh ? promote(l->ty) : common(l->ty, r->ty);
	if (isflo(n->opty) && k != N_ADD && k != N_SUB && k != N_MUL && k != N_DIV) badop(t);
	n->b = cast(r, n->opty);
	return n;
}

// Scopes

static Var **marks;     // the last local from before each scope
static int cmarks;

static void enter(void) {
	if (++depth >= cmarks) marks = realloc(marks, (cmarks = depth * 2 + 64) * sizeof *marks);
	if (!marks) fail("out of memory");
	marks[depth] = locals;
}

static void leave(void) {
	for (; scope && scope->depth == depth; scope = scope->snext) scope->name->var = scope->outer;
	for (; tags && tags->depth == depth; tags = tags->next) tags->name->tag = tags->was;
	depth--;
	// an if reads one more token to look for else, so a name may have been read before the scope ended
	if (yychar == ID || yychar == TYPE) yychar = tok->name->var && tok->name->var->kind == V_TYPEDEF ? TYPE : ID;
}

static void bind(Var *v) {
	v->depth = depth;
	v->outer = v->name->var;
	v->name->var = v;
	v->snext = scope;
	scope = v;
}

static void bindtag(Name *n, Type *t) {
	TagUse *u = mk(sizeof *u);
	u->name = n;
	u->was = n->tag;
	u->depth = depth;
	u->next = tags;
	tags = u;
	t->depth = depth;
	n->tag = t;
}

// Lists are kept as their last node, which links to the first. Adds n, a node or a list, after l
static Node *add(Node *l, Node *n) {
	if (!n) return l;
	if (!n->next) n->next = n;
	if (!l) return n;
	Node *first = l->next;
	l->next = n->next;
	n->next = first;
	return n;
}
// The first of a list that's done, which ends in NULL from now on
static Node *done(Node *l) {
	if (!l) return NULL;
	Node *first = l->next;
	l->next = NULL;
	return first;
}
static Node *wrap(int k, Type *ty, Node *a, Tok *t) {
	Node *n = node(k, ty, t);
	n->a = a;
	return n;
}

// Expressions

static i64 constant(Node *n) {
	if (!isk(n) || !isint(n->ty)) die(n->tok, "constant expected");
	return n->v;
}

// Sizes of the variable length arrays in t, worked out where it's declared
static Node *vlasizes(Type *t) {
	if (!t->base || t->kind == TY_FUNC) return NULL;
	Node *n = vlasizes(t->base);
	if (t->kind == TY_VLA && !t->vsize && t->vlen) {
		t->vsize = newlocal(NULL, &tulong);
		Node *s = assign(varnode(t->vsize, tok), bin(N_MUL, &tulong, cast(rval(t->vlen), &tulong), sizenode(t->base, tok)), tok);
		n = n ? comma(n, s) : s;
	}
	return n;
}

static Var *strings;

static Symb *datasym(Var *v, int n, int align) {
	Symb *s = newsym(v, S_DATA);
	s->size = n;
	s->align = align;
	return s;
}

static Var *anon(Type *ty) {
	Var *v = newvar(NULL, ty, V_GLOBAL);
	v->sym = fmt(".L%d", nanon++);
	v->stat = v->defined = true;
	return v;
}

static Var *strvar(Tok *t) {
	int n = size(t->ty);
	for (Var *v = strings; v; v = v->lnext)
		if (size(v->ty) == n && v->ty->base == t->ty->base && !memcmp(v->symb->code.p, t->str, n)) return v;
	Var *v = anon(t->ty);
	Symb *s = datasym(v, n, size(t->ty->base));
	putn(&s->code, t->str, n);
	v->lnext = strings;
	strings = v;
	return v;
}

static Mem *findmem(Type *t, Name *n) {
	for (Mem *m = t->body->mem; m; m = m->next) {
		if (m->name == n) return m;
		if (!m->name && isagg(m->ty) && findmem(m->ty, n)) return m;
	}
	return NULL;
}

static Node *member(Node *n, Tok *name, Tok *t) {
	if (!isagg(n->ty)) die(t, "this isn't a struct or union");
	if (n->ty->q & Q_ATOMIC) die(t, "an atomic struct can only be used as a whole");
	size(n->ty);
	for (;;) {
		Mem *m = findmem(n->ty, name->name);
		if (!m) die(name, "there's no member %s", name->s);
		n = wrap(N_MEMBER, qual(m->ty, m->ty->q | n->ty->q), n, t);
		n->mem = m;
		if (m->name) return n;
	}
}

static Node *pointed(Node *n, Tok *t) {
	n = rval(n);
	if (!isptr(n->ty)) die(t, "%s needs a pointer", t->s);
	return deref(n, t);
}

static Node *call(Node *f, Node *args, Tok *t) {
	f = rval(f);
	if (!isptr(f->ty) || f->ty->base->kind != TY_FUNC) die(t, "this isn't a function");
	Type *ft = f->ty->base;
	if (ft->base->kind != TY_VOID) size(ft->base);
	Node *n = wrap(N_CALL, qual(ft->base, 0), f, t);
	n->b = done(args);
	Var *p = ft->params;
	for (Node *w = n->b; w; w = w->next) {
		Node *a = w->a;
		if (p) {
			a = convert(a, p->ty, w->tok);
			// it's defined with no prototype, so it gets what one that's only declared would
			if (ft->old && a->ty->kind == TY_FLOAT) a = cast(a, &tdouble);
			p = p->pnext;
		} else {
			if (!ft->va && !ft->old) die(w->tok, "too many args");
			a = rval(a);
			if (a->ty->kind == TY_VOID) die(w->tok, "void has no value");
			if (a->ty->kind == TY_FLOAT) a = cast(a, &tdouble);
			else if (!isagg(a->ty)) a = cast(a, promote(a->ty));
		}
		w->a = a;
		w->ty = a->ty;
	}
	if (p) die(t, "too few args");
	return n;
}

static Node *asmexpr(Type *ty, Tok *text, Node *args, Tok *t) {
	ty = qual(ty, 0);
	if (ty->kind != TY_VOID && !isscalar(ty)) die(t, "__asm__ gives a number, a pointer or void");
	if (text->ty->base != &tchar) die(text, "__asm__ needs its text");
	Buf b = {0};
	// what it leaves may have more bits than a char or short
	bool small = isint(ty) && size(ty) < 4;
	Node *n = node(N_ASM, small ? &tint : ty, t);
	n->b = done(args);
	for (Node *w = n->b; w; w = w->next) {
		w->a = scalar(w->a);
		w->ty = w->a->ty;
		put1(&b, wt(w->ty));
	}
	put1(&b, 0);
	n->code = mk(sizeof *n->code);
	assemble(text, text->str, (char *)b.p, wt(ty), n->code);
	return small ? cast(n, ty) : n;
}

// What <stdatomic.h> has as macros. args are the address of something atomic & the rest
static Node *atomic(char *s, Node *args, Tok *t) {
	static const struct { char *s; int op; } ops[] = {
		{ "add", N_ADD }, { "sub", N_SUB }, { "or", N_OR }, { "xor", N_XOR }, { "and", N_AND }, { "swap", N_ASSIGN }
	};
	Node *l = deref(rval(args->a), t);
	bool agg = isagg(l->ty);
	if (!strcmp(s, "lockfree")) return num(!agg, &tbool, t);
	canset(l, t);
	if (!args->next) die(t, "too few args");
	Node *b = args->next->a, *set;
	if (!strcmp(s, "cas")) {
		if (!args->next->next) die(t, "too few args");
		Type *ty = qual(l->ty, 0);
		b = convert(b, ptrto(ty), t);
		Node *c = convert(args->next->next->a, ty, t);
		if (agg) {
			Var *v = kept(c, &set);
			return comma(set, cast(locked("__atomic_cas", &tint, l, deref(b, t), varnode(v, t), t), &tbool));
		}
		Node *n = node(N_CAS, &tbool, t);
		n->a = l;
		n->b = b;
		n->c = c;
		return n;
	}
	for (int i = 0; i < (int)(sizeof ops / sizeof *ops); i++) {
		if (strcmp(s, ops[i].s)) continue;
		if (ops[i].op != N_ASSIGN) {
			if (!isint(l->ty) && !isptr(l->ty)) badop(t);
			return opassign(ops[i].op, l, b, t, true);
		}
		if (!agg) return opassign(N_ASSIGN, l, b, t, true);
		Var *v = kept(convert(b, l->ty, t), &set);
		return comma(comma(set, locked("__atomic_swap", &tvoid, l, varnode(v, t), NULL, t)), varnode(v, t));
	}
	die(t, "%s isn't there", t->s);
}

// Complex numbers

// One that was worked out: pre goes first, & im is NULL when it's real
typedef struct { Node *pre, *re, *im; } Cx;

// v as something that can be used more than once. What sets it goes on *pre
static Node *held(Node *v, Node **pre) {
	if (isk(v)) return v;
	Node *set;
	Var *l = kept(v, &set);
	*pre = comma(*pre, set);
	return varnode(l, v->tok);
}
static Node *cxnode(Node *pre, Node *re, Node *im, Type *ty) {
	Node *n = wrap(N_CX, ty, re, re->tok);
	n->b = im;
	return comma(pre, n);
}
static Node *cxpart(Node *n, bool im);
static Cx split(Node *n) {
	Cx c = {0};
	for (; n->k == N_COMMA && !n->v; n = n->b) c.pre = comma(c.pre, n->a);
	if (!iscx(n->ty)) { c.re = held(n, &c.pre); return c; }
	Node *re = n->a, *im = n->b;
	if (n->k != N_CX) {
		if (n->k != N_VAR) n = held(n, &c.pre);
		re = cxpart(n, false);
		im = cxpart(n, true);
	}
	c.re = held(re, &c.pre);
	c.im = held(im, &c.pre);
	return c;
}
// The imaginary part of n, or the real one
static Node *cxpart(Node *n, bool im) {
	Mem *m = n->ty->body->mem;
	Node *p = wrap(N_MEMBER, qual(m->ty, n->ty->q), n, n->tok);
	p->mem = im ? m->next : m;
	return p;
}
static Node *negated(Node *n) { return isk(n) ? flo(-n->f, n->ty, n->tok) : wrap(N_NEG, n->ty, n, n->tok); }

static Node *logic(int k, Node *a, Node *b, Tok *t);
static Node *cxcast(Node *n, Type *ty) {
	if (iscx(ty) && iscx(n->ty) && ty->body == n->ty->body) return n;
	Type *p = part(ty);
	if (!iscx(n->ty)) return cxnode(NULL, cast(n, p), flo(0, p, n->tok), ty);
	// constants are looked for in what's worked out
	if (!iscx(ty) && ty->kind != TY_BOOL && n->k != N_CX && n->k != N_COMMA) return cast(cxpart(n, false), ty);
	Cx c = split(n);
	if (iscx(ty)) return cxnode(c.pre, cast(c.re, p), cast(c.im, p), ty);
	return comma(c.pre, cast(ty->kind == TY_BOOL ? logic(N_LOR, c.re, c.im, n->tok) : c.re, ty));
}

static Node *cxbinary(int k, Node *a, Node *b, Tok *t) {
	if (!isarith(a->ty) || !isarith(b->ty)) badop(t);
	Type *ty = common(a->ty, b->ty), *p = part(ty);
	Cx x = split(a), y = split(b);
	Node *pre = y.pre ? comma(x.pre, y.pre) : x.pre;
	Node *xr = cast(x.re, p), *xi = x.im ? cast(x.im, p) : NULL, *yr = cast(y.re, p), *yi = y.im ? cast(y.im, p) : NULL;
	switch (k) {
	case N_EQ: case N_NE: {
		Node *no = flo(0, p, t);
		return comma(pre, logic(k == N_EQ ? N_LAND : N_LOR, bin(k, &tint, xr, yr), bin(k, &tint, xi ? xi : no, yi ? yi : no), t));
	}
	case N_ADD: case N_SUB:
		return cxnode(pre, bin(k, p, xr, yr), !yi ? xi : xi ? bin(k, p, xi, yi) : k == N_ADD ? yi : negated(yi), ty);
	case N_MUL: case N_DIV: break;
	default: badop(t);
	}
	if (!yi) return cxnode(pre, bin(k, p, xr, yr), bin(k, p, xi, yr), ty);
	if (!xi) {
		if (k == N_MUL) return cxnode(pre, bin(k, p, xr, yr), bin(k, p, xr, yi), ty);
		xi = flo(0, p, t);
	}
	if (isk(xr) && isk(xi) && isk(yr) && isk(yi)) {
		Parts r = k == N_MUL ? __cxmul(xr->f, xi->f, yr->f, yi->f) : __cxdiv(xr->f, xi->f, yr->f, yi->f);
		return cxnode(pre, flo(r.re, p, t), flo(r.im, p, t), ty);
	}
	Var *f = libfunc(k == N_MUL ? "__cxmul" : "__cxdiv", cxof(&tdouble), &tdouble, &tdouble, 4);
	Node *args = add(NULL, wrap(N_CAST, NULL, xr, t));
	args = add(args, wrap(N_CAST, NULL, xi, t));
	args = add(args, wrap(N_CAST, NULL, yr, t));
	args = add(args, wrap(N_CAST, NULL, yi, t));
	return comma(pre, cast(call(varnode(f, t), args, t), ty));
}

// l so that it can be read & set, with what it needs worked out once
static Node *once(Node *l, Node **pre) {
	if (l->k == N_VAR) return l;
	if (l->k == N_MEMBER) {
		Node *n = wrap(N_MEMBER, l->ty, once(l->a, pre), l->tok);
		n->mem = l->mem;
		return n;
	}
	return deref(held(addrof(l, ptrto(l->ty)), pre), l->tok);
}

static Node *atomic(char *s, Node *args, Tok *t);
static Node *cxassign(int k, Node *l, Node *r, Tok *t) {
	Node *pre = NULL, *set;
	if (t->op == INCDEC) badop(t);
	if (!(l->ty->q & Q_ATOMIC)) {
		l = once(l, &pre);
		return comma(pre, plainassign(l, convert(cxbinary(k, l, r, t), l->ty, t), t));
	}
	// again until nothing else came in between
	if (!isarith(l->ty) || !isarith(r->ty)) badop(t);
	Node *p = held(addrof(l, ptrto(l->ty)), &pre);
	r = held(r, &pre);
	Var *old = kept(rval(deref(p, t)), &set), *new = newlocal(NULL, old->ty);
	pre = comma(pre, set);
	set = plainassign(varnode(new, t), convert(cxbinary(k, varnode(old, t), r, t), old->ty, t), t);
	Node *args = add(NULL, wrap(N_CAST, NULL, p, t));
	args = add(args, wrap(N_CAST, NULL, addrof(varnode(old, t), ptrto(old->ty)), t));
	args = add(args, wrap(N_CAST, NULL, varnode(new, t), t));
	pre = comma(pre, wrap(N_REPEAT, &tvoid, comma(tovoid(set), atomic("cas", done(args), t)), t));
	return comma(pre, varnode(new, t));
}

static Node *builtin(Tok *t, Node *args) {
	char *s = t->s + 10;
	Node *a = done(args), *n;
	if (!strcmp(s, "nan") || !strcmp(s, "inf")) return flo(strtod(s, NULL), &tfloat, t);
	if (!a) die(t, "too few args");
	if (!strncmp(s, "atomic_", 7)) {
		Type *p = rval(a->a)->ty;
		if (!isptr(p) || !(p->base->q & Q_ATOMIC)) die(t, "this needs the address of something _Atomic");
		return atomic(s + 7, a, t);
	}
	if (!strcmp(s, "va_start")) {
		if (!curfn || !curfn->ty->va) die(t, "va_start needs a function with ...");
		canset(a->a, t);
		return assign(a->a, node(N_VAPTR, a->a->ty, t), t);
	}
	if (!strcmp(s, "complex")) {
		if (!a->next) die(t, "too few args");
		Node *re = rval(a->a), *im = rval(a->next->a);
		if (!isflo(re->ty) || !isflo(im->ty)) die(t, "a complex number is made of two floats");
		Type *p = common(re->ty, im->ty);
		return cxnode(NULL, cast(re, p), cast(im, p), cxof(p));
	}
	if (!strcmp(s, "cimag")) {
		Node *z = rval(a->a);
		if (!iscx(z->ty)) die(t, "a complex number expected");
		return cxpart(z, true);
	}
	if (!strcmp(s, "alloca")) return wrap(N_ALLOCA, ptrto(&tvoid), convert(a->a, &tint, t), t);
	n = wrap(N_SETJMP, &tint, convert(a->a, ptrto(&tint), t), t);
	n->var = name("__sjid")->var;
	if (!n->var || !curfn) die(t, "setjmp needs <setjmp.h>");
	sawsj = true;
	return n;
}

// Each arg takes 8 bytes. A struct's has its address
static Node *vaarg(Node *ap, Type *ty, Tok *t) {
	Node *p = opassign(N_ADD, ap, num(8, &tint, t), t, true);
	return isagg(ty) ? deref(deref(cast(p, ptrto(ptrto(ty))), t), t) : deref(cast(p, ptrto(ty)), t);
}

static Node *generic(Node *c, Node *list, Tok *t) {
	Node *def = NULL;
	Type *ct = qual(rval(c)->ty, 0);
	for (Node *n = done(list); n; n = n->next) {
		if (!n->ty) def = n->a;
		else if (same(n->ty, ct, false)) return n->a;
	}
	if (!def) die(t, "_Generic has nothing for this type");
	return def;
}

static Node *ident(Tok *t) {
	Var *v = t->name->var;
	if (!v && curfn && !strcmp(t->s, "__func__")) {
		Tok f = { .str = curfn->name->s, .ty = arrayof(&tchar, curfn->name->len + 1) };
		Node *n = varnode(strvar(&f), t);
		n->ty = qual(n->ty, Q_CONST);
		return n;
	}
	if (!v) die(t, t->next->s[0] == '(' ? "%s isn't declared. A header may be missing" : "%s isn't declared", t->s);
	if (v->kind == V_ENUM) return num(v->v, &tint, t);
	if (v->ty->kind == TY_VLA) return v->body;
	return varnode(v, t);
}

static Node *casted(Type *ty, Node *n, Tok *t) {
	Node *vs = vlasizes(ty);
	n = rval(n);
	if (ty->kind == TY_VOID) return tovoid(n);
	if (!isscalar(part(ty)) || !isscalar(part(n->ty))) die(t, "only numbers & pointers can be cast");
	if ((isptr(ty) && isflo(part(n->ty))) || (isptr(n->ty) && isflo(part(ty)))) die(t, "a pointer & a float can't be cast");
	return comma(vs, cast(n, qual(ty, 0)));
}

static Node *unary(Tok *t, Node *n) {
	if (t->op == '&') {
		if (n->ty->kind == TY_FUNC) return rval(n);
		if (!islval(n)) die(t, "this has no address");
		if (n->k == N_MEMBER && n->mem->bit) die(t, "a bit-field has no address");
		return addrof(n, ptrto(n->ty));
	}
	if (t->op == '*') {
		n = rval(n);
		return isptr(n->ty) && n->ty->base->kind == TY_FUNC ? n : pointed(n, t);
	}
	n = t->op == '!' ? test(n) : rval(n);
	if (iscx(n->ty) && t->op != '~') {
		Cx c = split(n);
		return cxnode(c.pre, t->op == '-' ? negated(c.re) : c.re, t->op == '-' ? negated(c.im) : c.im, qual(n->ty, 0));
	}
	n = scalar(n);
	if (t->op == '!') return isk(n) ? num(!truth(n), &tint, t) : wrap(N_NOT, &tint, n, t);
	if (!isnum(n->ty) || (t->op == '~' && !isint(n->ty))) badop(t);
	n = cast(n, promote(n->ty));
	if (t->op == '~') return bin(N_XOR, n->ty, n, num(-1, n->ty, t));
	if (t->op == '+') return n;
	if (isk(n)) return isflo(n->ty) ? flo(-n->f, n->ty, t) : num(-(u64)n->v, n->ty, t);
	return wrap(N_NEG, n->ty, n, t);
}

// sizeof or _Alignof
static Node *sizeofnode(Tok *t, Type *ty) {
	if (t->v) { size(isarr(ty) ? ty->base : ty); return num(alignof1(ty), &tulong, t); }
	return comma(vlasizes(ty), cast(sizenode(ty, t), &tulong));
}

static Node *logic(int k, Node *a, Node *b, Tok *t) {
	a = test(a);
	b = test(b);
	if (isk(a)) {
		if (truth(a) == (k == N_LOR)) return num(k == N_LOR, &tint, t);
		if (isk(b)) return num(truth(b), &tint, t);
	}
	Node *n = wrap(k, &tint, a, t);
	n->b = b;
	return n;
}

static Node *choose(Node *c, Node *a, Node *b, Tok *t) {
	c = test(c);
	a = rval(a);
	b = rval(b);
	Type *ty;
	if (isarith(a->ty) && isarith(b->ty)) ty = common(a->ty, b->ty);
	else if (a->ty->kind == TY_VOID || b->ty->kind == TY_VOID) ty = &tvoid;
	else if (isagg(a->ty)) {
		if (!isagg(b->ty) || a->ty->body != b->ty->body) badop(t);
		ty = qual(a->ty, 0);
	} else if (isptr(a->ty) && isptr(b->ty)) {
		if (isnull(a)) ty = b->ty;
		else if (isnull(b)) ty = a->ty;
		else {
			int q = a->ty->base->q | b->ty->base->q;
			Type *x = a->ty->base, *y = b->ty->base;
			if (!same(x, y, true) && x->kind != TY_VOID && y->kind != TY_VOID) warn(t, "pointers to different types");
			ty = ptrto(qual(y->kind == TY_VOID ? y : x, q));
		}
	} else if (isptr(a->ty) && isint(b->ty)) {
		if (!isnull(b)) warn(t, "a pointer & a number");
		ty = a->ty;
	} else if (isptr(b->ty) && isint(a->ty)) {
		if (!isnull(a)) warn(t, "a pointer & a number");
		ty = b->ty;
	} else badop(t), ty = NULL;
	ty = qual(ty, 0);
	if (isscalar(ty) || iscx(ty)) { a = cast(a, ty); b = cast(b, ty); }
	if (isk(c)) {
		Node *r = truth(c) ? a : b;
		if (ty->kind == TY_VOID) return tovoid(r);
		return r;
	}
	Node *n = node(N_COND, ty, t);
	n->a = c;
	n->b = a;
	n->c = b;
	return n;
}

// Declarations

struct Spec {
	bool tdef, stat, ext, inl, tls;
	int c, q, align;
	char *mod, *field;
	Type *ty;
	Type *in;    // the struct its names are members of
	Var *v;      // the last one declared
	Node *code;  // what sets them
};

static Type *base(Spec *sp) {
	if (!sp->ty) die(tok, "these don't make a type");
	if (sp->q & Q_ATOMIC && (isarr(sp->ty) || sp->ty->kind == TY_FUNC)) die(tok, "an array or function can't be _Atomic");
	return sp->q ? qual(sp->ty, sp->ty->q | sp->q) : sp->ty;
}
// _Atomic(ty)
static Type *atomictype(Type *ty, Tok *t) {
	if (isarr(ty) || ty->kind == TY_FUNC || ty->q) die(t, "this type can't be in _Atomic()");
	return qual(ty, Q_ATOMIC);
}

enum { VOID = 1, BOOL = 4, CHAR = 16, SHORT = 64, INT = 256, LONG = 1024, FLOAT = 4096, DOUBLE = 1 << 14, SIGNED = 1 << 16, UNSIGNED = 1 << 18, COMPLEX = 1 << 20, OTHER = 1 << 22 };

// Adds a word of a type, or with ty all of one
static Spec *addtype(Spec *sp, Tok *t, Type *ty) {
	if (!sp) sp = mk(sizeof *sp);
	sp->c += ty ? OTHER : t->v;
	switch (sp->c) {
	case OTHER: break;
	case VOID: ty = &tvoid; break;
	case BOOL: ty = &tbool; break;
	case CHAR: ty = &tchar; break;
	case SIGNED + CHAR: ty = &tschar; break;
	case UNSIGNED + CHAR: ty = &tuchar; break;
	case SHORT: case SHORT + INT: case SIGNED + SHORT: case SIGNED + SHORT + INT: ty = &tshort; break;
	case UNSIGNED + SHORT: case UNSIGNED + SHORT + INT: ty = &tushort; break;
	case INT: case SIGNED: case SIGNED + INT: ty = &tint; break;
	case UNSIGNED: case UNSIGNED + INT: ty = &tuint; break;
	case LONG: case LONG + INT: case SIGNED + LONG: case SIGNED + LONG + INT: ty = &tlong; break;
	case UNSIGNED + LONG: case UNSIGNED + LONG + INT: ty = &tulong; break;
	case LONG + LONG: case LONG + LONG + INT: case SIGNED + LONG + LONG: case SIGNED + LONG + LONG + INT: ty = &tllong; break;
	case UNSIGNED + LONG + LONG: case UNSIGNED + LONG + LONG + INT: ty = &tullong; break;
	case FLOAT: ty = &tfloat; break;
	case DOUBLE: ty = &tdouble; break;
	case LONG + DOUBLE: ty = &tldouble; break;
	case COMPLEX: case COMPLEX + LONG: break; // more has to come
	case COMPLEX + FLOAT: ty = cxof(&tfloat); break;
	case COMPLEX + DOUBLE: ty = cxof(&tdouble); break;
	case COMPLEX + LONG + DOUBLE: ty = cxof(&tldouble); break;
	default: die(t, "these don't make a type");
	}
	sp->ty = ty;
	return sp;
}

// Adds any other specifier
static Spec *addspec(Spec *sp, Tok *t) {
	if (!sp) sp = mk(sizeof *sp);
	if (t->op == ALIGNAS) {
		if (t->v < 0 || t->v > 65536 || (t->v & (t->v - 1))) die(t, "bad alignment");
		if (t->v > sp->align) sp->align = t->v;
	} else if (t->op == IMPORT) {
		// a function waxos gives: _Import("module", "name")
		sp->mod = t->next->next->str;
		sp->field = t->next->next->next->next->str;
	} else if (t->s[0] == 't') sp->tdef = true;
	else if (!strcmp(t->s, "static")) sp->stat = true;
	else if (t->s[0] == 'e') sp->ext = true;
	else if (t->s[0] == 'i') sp->inl = true;
	else if (!strcmp(t->s, "_Thread_local")) sp->tls = true;
	else sp->q |= t->v;
	return sp;
}

// A declarator is a Var whose type has no base yet. The base goes in here
static Type *fill(Type *t, Type *base) {
	if (!t) return base;
	base = t->base = fill(t->base, base);
	if (t->kind == TY_FUNC && (base->kind == TY_FUNC || isarr(base))) die(tok, "a function can't return this");
	if (isarr(t)) {
		if (base->kind != TY_VLA && !complete(base)) die(tok, "an array can't hold this");
		if (base->kind == TY_VLA && t->kind == TY_ARRAY) {
			t->kind = TY_VLA;
			t->vlen = num(t->len, &tint, tok);
		}
	}
	return t;
}
static Var *declarator(Tok *t, Type *ty) {
	Var *v = newvar(t && t->kind == T_ID ? t->name : NULL, ty, V_LOCAL);
	v->tok = t ? t : tok;
	return v;
}
// What's declared has ty round what it had
static Var *around(Var *v, Type *ty) {
	Type **p = &v->ty;
	while (*p) p = &(*p)->base;
	*p = ty;
	return v;
}
static Type *ptrq(int q) {
	Type *t = ptrto(NULL);
	t->q = q;
	return t;
}

static Type *arraytype(int q, Node *n) {
	Type *t = arrayof(NULL, -1);
	t->q = q; // a parameter's, for the pointer it becomes
	if (!n) return t;
	n = rval(n);
	if (!isint(n->ty)) die(n->tok, "an array's length must be a whole number");
	if (isk(n)) {
		if (n->v < 0 || n->v > 0x7fffffff) die(n->tok, "bad array length");
		t->len = n->v;
	} else {
		t->kind = TY_VLA;
		t->vlen = n;
	}
	return t;
}

static Type *typename(Spec *sp, Var *v) {
	if ((v && v->name) || sp->tdef || sp->stat || sp->ext || sp->tls) die(tok, "only a type can be here");
	return fill(v ? v->ty : NULL, base(sp));
}

static Var *param(Spec *sp, Var *v) {
	if (!v) v = declarator(NULL, NULL);
	if (sp->tls) die(v->tok, "a parameter can't be _Thread_local");
	Type *p = fill(v->ty, base(sp));
	if (isarr(p)) p = qual(ptrto(p->base), p->q);
	else if (p->kind == TY_FUNC) p = ptrto(p);
	v->ty = p;
	if (v->name) {
		if (v->name->var && v->name->var->depth == depth) die(v->tok, "there are two parameters %s", v->name->s);
		bind(v);
	}
	return v;
}
static Var *addvar(Var *l, Var *v) {
	Var **p = &l;
	while (*p) p = &(*p)->pnext;
	*p = v;
	return l;
}

// Ends the scope of a function's params, giving its type
static Type *functype(Var *params, bool va, bool old) {
	leave();
	Type *f = newtype(TY_FUNC, NULL);
	if (params && !old && !va && !params->pnext && params->ty->kind == TY_VOID && !params->name) params = NULL;
	for (Var *p = params; p && !old; p = p->pnext)
		if (p->ty->kind == TY_VOID) die(p->tok, "a parameter can't be void");
	f->params = params;
	f->va = va;
	f->old = old;
	return f;
}

static Type *tagged(Tok *su, Tok *t, bool own) {
	int kind = su->s[0] == 's' ? TY_STRUCT : TY_UNION;
	Name *n = t ? t->name : NULL;
	Type *ty = n ? n->tag : NULL;
	if (!ty || (own && ty->depth != depth)) {
		ty = newtype(kind, NULL);
		ty->body = mk(sizeof *ty->body);
		ty->body->name = n;
		ty->body->align = 1;
		if (n) bindtag(n, ty);
	} else if (ty->kind != kind) die(t, "%s is another kind of tag", n->s);
	return ty;
}

static Type *opentag(Tok *su, Tok *t) {
	Type *ty = tagged(su, t, true);
	if (ty->body->done) die(t, "struct %s is defined twice", t->s);
	ty->body->end = &ty->body->mem;
	return ty;
}

static void addmem(Spec *sp, Var *v, Node *width) {
	Body *b = sp->in->body;
	bool uni = sp->in->kind == TY_UNION;
	Mem *m = mk(sizeof *m);
	m->ty = fill(v ? v->ty : NULL, base(sp));
	m->name = v ? v->name : NULL;
	Tok *t = v ? v->tok : tok;
	if (!m->name && !width && (!isagg(m->ty) || iscx(m->ty))) die(t, "member name expected");
	if (sp->tls) die(t, "a member can't be _Thread_local");
	if (m->name && findmem(sp->in, m->name)) die(t, "there are two members %s", m->name->s);
	if (b->flex) die(t, "an array with no length must be last");
	if (m->ty->kind == TY_ARRAY && m->ty->len < 0) {
		if (uni || !b->mem) die(t, "this array needs a length");
		b->flex = true;
		m->ty = arrayof(m->ty->base, 0);
	} else if (m->ty->kind == TY_VLA || !complete(m->ty)) die(t, "a member can't have this type");
	int al = m->align = sp->align > alignof1(m->ty) ? sp->align : alignof1(m->ty), n = size(m->ty);
	i64 bits = uni ? 0 : b->bits;
	if (width) {
		if (!isint(m->ty)) die(t, "a bit-field must be a whole number");
		if (m->ty->q & Q_ATOMIC) die(t, "a bit-field can't be _Atomic");
		m->bit = true;
		m->width = constant(width);
		if (m->width < 0 || m->width > (m->ty->kind == TY_BOOL ? 1 : n * 8) || (!m->width && m->name)) die(t, "bad bit-field width");
		// one doesn't cross a boundary of its type
		if (!m->width || bits / (n * 8) != (bits + m->width - 1) / (n * 8)) bits = (bits + n * 8 - 1) / (n * 8) * (n * 8);
		m->off = bits / (n * 8) * n;
		m->bitoff = bits % (n * 8);
		bits += m->width;
		if (!m->name) al = 1;
	} else {
		i64 at = ((bits + 7) / 8 + al - 1) / al * al;
		m->off = at;
		bits = (at + n) * 8;
	}
	if (bits / 8 > 0x7fffffff) die(t, "struct is too large");
	if (al > b->align) b->align = al;
	if ((bits + 7) / 8 > b->size) b->size = (bits + 7) / 8;
	b->bits = bits;
	if (m->name || isagg(m->ty)) { *b->end = m; b->end = &m->next; }
}

static Type *closetag(Type *ty) {
	Body *b = ty->body;
	b->size = (b->size + b->align - 1) / b->align * b->align;
	b->done = true;
	findleaves(b, ty->kind == TY_UNION);
	return ty;
}

static Type *enumtag(Tok *t) {
	if (!t->name->tag || t->name->tag->kind != TY_INT) die(t, "enum %s isn't defined", t->s);
	return &tint;
}
static Var *enumerator(Var *last, Tok *t, Node *n) {
	i64 v = n ? constant(n) : last ? last->v + 1 : 0;
	if (v != (int)v) die(t, "%s doesn't fit in an int", t->s);
	if (t->name->var && t->name->var->depth == depth) die(t, "%s is declared twice", t->s);
	Var *e = newvar(t->name, &tint, V_ENUM);
	e->v = v;
	bind(e);
	return e;
}

// Initializers

typedef struct Init Init;
struct Init {
	Type *ty;
	Mem *mem;     // when it's in a struct
	Node *e;      // its value, or for an array the string to copy
	Init **kid;   // an element or member each, NULL for those left out
	int n, cap;
	int which;    // a union's member, from 1
};

static int nkids(Type *t) {
	if (t->kind == TY_ARRAY) return t->len;
	int n = 0;
	for (Mem *m = t->body->mem; m; m = m->next) n++;
	return n;
}

static Init *newinit(Type *ty) {
	Init *in = mk(sizeof *in);
	in->ty = ty;
	return in;
}

static Init *kid(Init *in, int i) {
	if (i >= in->cap) {
		int c = in->cap ? in->cap : in->ty->kind == TY_ARRAY && in->ty->len > 0 ? in->ty->len : 8;
		while (c <= i) c *= 2;
		Init **k = mk(c * sizeof *k);
		if (in->n) memcpy(k, in->kid, in->n * sizeof *k);
		in->kid = k;
		in->cap = c;
	}
	if (i >= in->n) in->n = i + 1;
	if (!in->kid[i]) {
		Type *ty = in->ty->base;
		Mem *m = NULL;
		if (isagg(in->ty)) {
			m = in->ty->body->mem;
			for (int j = 0; j < i; j++) m = m->next;
			ty = m->ty;
			if (in->ty->kind == TY_UNION) {
				if (in->which && in->which != i + 1) in->kid[in->which - 1] = NULL;
				in->which = i + 1;
			}
		}
		in->kid[i] = newinit(ty);
		in->kid[i]->mem = m;
	}
	return in->kid[i];
}

static void init(Init *in);

// An initializer is read as N_COMMA nodes: a is its value, or b the list in its braces, & c its designators
static Node *vals;      // the next to use

// Takes one designator, .name or [i], giving which of in's parts it is
static int designator(Init *in, Node **d) {
	Node *n = *d;
	Tok *t = n->tok;
	if (n->k == N_DEREF) {
		if (in->ty->kind != TY_ARRAY) die(t, "this isn't an array");
		if (n->v < 0 || (in->ty->len >= 0 && n->v >= in->ty->len)) die(t, "past the end of the array");
		*d = n->next;
		return n->v;
	}
	if (!isagg(in->ty)) die(t, "this isn't a struct or union");
	Mem *m = findmem(in->ty, t->name);
	if (!m) die(t, "there's no member %s", t->s);
	int i = 0;
	for (Mem *p = in->ty->body->mem; p != m; p = p->next) i++;
	// for one in an anonymous struct, the same name is looked up again there
	if (m->name) *d = n->next;
	return i;
}

// in's parts from i on. Without braces it takes only as many as there are
static void parts(Init *in, bool braces, int i);

// Sets what designators d mean, giving which of in's parts that was in
static int designated(Init *in, Node *d) {
	int i = designator(in, &d);
	Init *k = kid(in, i);
	if (d) parts(k, false, designated(k, d) + 1);
	else init(k);
	return i;
}

static void parts(Init *in, bool braces, int i) {
	int max = in->ty->kind == TY_UNION ? (i ? i : 1) : nkids(in->ty);
	while (vals) {
		Node *d = vals->c;
		if (!braces && (d || (max >= 0 && i >= max))) return;
		if (d) {
			vals->c = NULL;
			i = designated(in, d) + 1;
			continue;
		}
		if (max >= 0 && i >= max) die(vals->tok, "too many values");
		init(kid(in, i++));
	}
}

static void init(Init *in) {
	Type *ty = in->ty;
	Node *v = vals, *rest = v->next, *s = v->a;
	in->e = NULL;
	in->kid = NULL;
	in->n = in->cap = in->which = 0;
	if (!s && v->b && !v->b->next && !v->b->c) s = v->b->a;
	vals = rest;
	if (ty->kind == TY_ARRAY && s && s->k == N_VAR && s->tok->kind == T_STR && isint(ty->base) && size(ty->base) == size(s->ty->base)) {
		if (ty->len < 0) in->ty = ty = arrayof(ty->base, s->ty->len);
		if (s->ty->len - 1 > ty->len) die(s->tok, "string is too long");
		in->e = s;
		return;
	}
	if (ty->kind == TY_ARRAY || (isagg(ty) && !iscx(ty))) {
		if (isagg(ty)) size(ty);
		if (!v->a) {
			vals = v->b;
			parts(in, true, 0);
			vals = rest;
		} else {
			// a whole struct, or else the value of its first member
			if (isagg(ty) && isagg(v->a->ty) && v->a->ty->body == ty->body) { in->e = rval(v->a); return; }
			vals = v;
			if (nkids(ty)) parts(in, false, 0);
		}
		if (ty->kind == TY_ARRAY && ty->len < 0) in->ty = arrayof(ty->base, in->n);
		return;
	}
	if (v->a) { in->e = convert(v->a, ty, v->tok); return; }
	if (!v->b) die(v->tok, "expression expected before '}'");
	vals = v->b;
	init(in);
	if (vals) die(vals->tok, "too many values");
	vals = rest;
}

static Init *initfor(Type *ty, Node *v) {
	Init *in = newinit(ty);
	vals = v;
	init(in);
	return in;
}

// Code that sets to from in. The rest of it is 0 already
static Node *initcode(Init *in, Node *to, Node *before, Tok *t) {
	// nothing else can use it yet
	if (to->ty->q & Q_ATOMIC) to->ty = qual(to->ty, to->ty->q & ~Q_ATOMIC);
	if (in->e) {
		Node *n;
		if (in->ty->kind == TY_ARRAY) {
			addrof(to, ptrto(to->ty)); // to is kept in memory
			n = node(N_COPY, &tvoid, t);
			n->a = to;
			n->b = in->e;
			int a = size(in->ty), b = size(in->e->ty);
			n->v = a < b ? a : b;
		} else n = assign(to, in->e, t);
		return comma(before ? tovoid(before) : NULL, n);
	}
	for (int i = 0; i < in->n; i++) {
		Init *k = in->kid[i];
		if (!k) continue;
		Node *x;
		if (k->mem) {
			x = node(N_MEMBER, k->ty, t);
			x->a = to;
			x->mem = k->mem;
		} else x = deref(ptradd(rval(to), num(i, &tint, t), N_ADD), t);
		x->ty = k->ty;
		before = initcode(k, x, before, t);
	}
	return before;
}

// Whether in gives every byte, so there's nothing to clear
static bool full(Init *in) {
	if (in->e) return !(in->ty->kind == TY_ARRAY && size(in->ty) > size(in->e->ty));
	// bytes between a small struct's leaves don't count
	if (!isagg(in->ty) || !in->ty->body->nleaf || in->ty->body->mixed || in->n < nkids(in->ty)) return false;
	for (int i = 0; i < in->n; i++)
		if (!in->kid[i] || !full(in->kid[i])) return false;
	return true;
}

static Node *initlocal(Var *v, Init *in, Tok *t) {
	Node *to = varnode(v, t), *z = NULL;
	to->ty = v->ty;
	if (!full(in)) {
		z = node(N_ZERO, &tvoid, t);
		z->a = to;
		z->v = size(v->ty);
	}
	return initcode(in, to, z, t);
}

// The value of n as a symbol plus a number, if it's known when linking
static bool address(Node *n, Var **v, i64 *add) {
	i64 a;
	Var *o;
	switch (n->k) {
	case N_NUM:
		if (isflo(n->ty)) return false;
		*v = NULL;
		*add = n->v;
		return true;
	case N_CAST: return n->a && size(n->ty) == 4 && !isflo(n->ty) && !isflo(n->a->ty) && address(n->a, v, add);
	case N_ADD: case N_SUB:
		if (!address(n->a, v, add) || !address(n->b, &o, &a) || o) return false;
		*add += n->k == N_ADD ? a : -a;
		return true;
	case N_ADDR:
		a = 0;
		for (n = n->a; n->k == N_MEMBER; n = n->a) a += n->mem->off;
		if (n->k == N_DEREF) {
			if (!address(n->a, v, add)) return false;
			*add += a;
			return true;
		}
		while (n->k == N_COMMA && n->v) n = n->b;
		if (n->k != N_VAR || n->var->kind == V_LOCAL || n->var->tls) return false;
		*v = n->var;
		*add = a;
		return true;
	}
	return false;
}

// The bits of f, in n bytes
static u64 bitsof(double f, int n) {
	u64 v;
	if (n == 8) { memcpy(&v, &f, 8); return f != f ? 0x7ff8000000000000ull : v; }
	float g = f;
	unsigned u;
	memcpy(&u, &g, 4);
	return f != f ? 0x7fc00000 : u;
}

static void initdata(Init *in, Symb *s, int at, Tok *t) {
	if (!in->e) {
		for (int i = 0; i < in->n; i++)
			if (in->kid[i]) initdata(in->kid[i], s, at + (in->kid[i]->mem ? in->kid[i]->mem->off : i * size(in->ty->base)), t);
		return;
	}
	Node *e = in->e;
	Type *ty = in->ty;
	int n = size(ty);
	if (at + n > s->code.n) while (s->code.n < at + n) put1(&s->code, 0);
	unsigned char *p = s->code.p + at;
	if (ty->kind == TY_ARRAY) {
		int m = size(e->ty);
		memcpy(p, e->var->symb->code.p, m < n ? m : n);
		return;
	}
	if (iscx(ty) && e->k == N_CX && isk(e->a) && isk(e->b)) {
		n /= 2;
		for (int i = 0; i < 2; i++) {
			u64 v = bitsof(i ? e->b->f : e->a->f, n);
			memcpy(p + i * n, &v, n);
		}
		return;
	}
	if (isagg(ty)) {
		// a struct from a compound literal
		while (e->k == N_COMMA) e = e->b;
		if (e->k != N_VAR || !e->var->symb || !e->var->stat) die(e->tok, "constant expected");
		Symb *o = e->var->symb;
		if (o->code.n) memcpy(p, o->code.p, o->code.n);
		for (int i = 0; i < o->nrel; i++) addrel(s, at + o->rel[i].off, o->rel[i].kind, o->rel[i].to, NULL, o->rel[i].add);
		return;
	}
	u64 v;
	if (isflo(ty)) {
		if (!isk(e)) die(e->tok, "constant expected");
		v = bitsof(e->f, n);
	} else {
		Var *o;
		i64 add;
		if (isk(e)) v = e->v;
		else {
			if (n != 4 || !address(e, &o, &add)) die(e->tok, "constant expected");
			v = add;
			if (o) {
				bool fn = o->ty->kind == TY_FUNC;
				addrel(s, at, fn ? R_FUNCPTR32 : R_ADDR32, newsym(o, S_UNDEF), NULL, add);
				v = 0;
			}
		}
	}
	if (in->mem && in->mem->bit) {
		u64 old = 0, mask = (in->mem->width == 64 ? 0 : 1ull << in->mem->width) - 1;
		for (int i = 0; i < n; i++) old |= (u64)p[i] << i * 8;
		v = (old & ~(mask << in->mem->bitoff)) | (v & mask) << in->mem->bitoff;
	}
	for (int i = 0; i < n; i++) p[i] = v >> i * 8;
}

static void define(Var *v, Init *in, Tok *t) {
	Type *ty = v->ty;
	int al = alignof1(ty);
	if (v->align > al) al = v->align;
	Symb *s = datasym(v, size(ty), al);
	if (in) {
		initdata(in, s, 0, t);
		// values for an array with no length make it larger
		if (s->code.n > s->size) s->size = s->code.n;
		while (s->code.n && !s->code.p[s->code.n - 1]) {
			bool used = false;
			for (int i = 0; i < s->nrel; i++)
				if (s->rel[i].off + 4 >= s->code.n) used = true;
			if (used) break;
			s->code.n--;
		}
	}
	v->defined = true;
}

static Node *compound(Type *ty, Node *list, Tok *t) {
	if (ty->kind == TY_VLA) die(t, "a compound literal can't have this type");
	Node *v = node(N_COMMA, NULL, t);
	v->b = done(list);
	Init *in = initfor(ty, v);
	if (depth == 0) {
		Var *a = anon(in->ty);
		define(a, in, t);
		return varnode(a, t);
	}
	Var *a = newlocal(NULL, in->ty);
	Node *n = comma(tovoid(initlocal(a, in, t)), varnode(a, t));
	n->v = 1;
	return n;
}

// Statements

static Node *exprstmt(Node *e, Tok *t) {
	if (!e) return NULL;
	Node *n = wrap(S_EXPR, NULL, e, t);
	n->sj = sawsj;
	sawsj = false;
	return n;
}
static Node *block(Node *list, Tok *t) { return wrap(S_BLOCK, NULL, done(list), t); }
// b has the locals of the scope that just ended, so that others can use the same place after it
static Node *owns(Node *b) {
	for (Var *v = locals; v != marks[depth + 1]; v = v->lnext) {
		if (v->inner) continue;
		v->inner = true;
		v->bnext = b->vars;
		b->vars = v;
	}
	return b;
}
// A declaration's code as one statement
static Node *one(Node *list) { return !list || !list->next ? list : block(list, list->tok); }

static Var *tentative;

static void imported(Var *v, Spec *sp) {
	if (!sp->mod) return;
	Symb *s = newsym(v, S_IMPORT);
	s->mod = sp->mod;
	s->field = sp->field;
	s->sig = sigof(v->ty, NULL);
}

// One name at file scope, or extern or a function in a block
static Var *global(Name *n, Type *ty, Spec *sp, Tok *t) {
	Var *v = n->var;
	// find what an inner extern means
	while (v && v->depth && v->kind == V_LOCAL) v = v->outer;
	bool fn = ty->kind == TY_FUNC;
	if (v && (v->kind == V_GLOBAL || v->kind == V_FUNC) && !(v->depth == 0 && v->sym && v->sym[0] == '.')) {
		if (!same(v->ty, ty, false)) die(t, "%s was declared with another type", n->s);
		if (sp->stat && !v->stat) die(t, "%s wasn't static before", n->s);
		if (sp->tls != v->tls) die(t, "%s is only _Thread_local in one place", n->s);
		// keep what's most complete
		if ((v->ty->kind == TY_ARRAY && v->ty->len < 0) || (fn && v->ty->old && !ty->old)) v->ty = ty;
		if (!sp->inl || sp->ext) v->weak = v->weak && sp->inl;
		imported(v, sp);
		return v;
	}
	if (n->var && n->var->depth == depth) die(t, "%s is declared twice", n->s);
	v = newvar(n, ty, fn ? V_FUNC : V_GLOBAL);
	v->sym = n->s;
	v->stat = sp->stat;
	v->tls = sp->tls;
	v->weak = sp->inl && !sp->stat && !sp->ext;
	bind(v);
	imported(v, sp);
	return v;
}

// One name, before what it's set to is read
static Spec *declare(Spec *sp, Var *v) {
	Name *n = v->name;
	Tok *t = v->tok;
	Type *ty = v->ty = fill(v->ty, base(sp));
	sp->v = NULL;
	if (!n) die(t, "name expected");
	if (sp->tls && (sp->tdef || ty->kind == TY_FUNC || (depth && !sp->stat && !sp->ext))) die(t, "%s can't be _Thread_local", n->s);
	bool twice = n->var && n->var->depth == depth;
	if (sp->tdef) {
		if (twice && (n->var->kind != V_TYPEDEF || !same(n->var->ty, ty, false))) die(t, "%s is declared twice", n->s);
		v->kind = V_TYPEDEF;
		bind(v);
		if (depth) sp->code = add(sp->code, exprstmt(vlasizes(ty), t));
		return sp;
	}
	if (!depth || ty->kind == TY_FUNC || sp->ext) {
		if (ty->kind == TY_VLA) die(t, "an array here needs a constant length");
		if (ty->kind == TY_VOID) die(t, "%s can't be void", n->s);
		v = global(n, ty, sp, t);
		if (sp->align > v->align) v->align = sp->align;
		v->tok = t;
		sp->v = v;
		return sp;
	}
	if (twice) die(t, "%s is declared twice", n->s);
	v->align = sp->align;
	if (sp->stat) {
		v->kind = V_GLOBAL;
		v->stat = true;
		v->tls = sp->tls;
		v->sym = fmt("%s.%d", n->s, nanon++);
	} else {
		sp->code = add(sp->code, exprstmt(vlasizes(ty), t));
		if (ty->kind == TY_VLA) {
			// a pointer to room on the stack. The name means what it points to
			Var *p = newlocal(NULL, ptrto(&tvoid));
			Node *al = wrap(N_ALLOCA, p->ty, cast(sizenode(ty, t), &tint), t);
			sp->code = add(sp->code, exprstmt(assign(varnode(p, t), al, t), t));
			v->body = deref(cast(varnode(p, t), ptrto(ty)), t);
			nvla++;
		} else {
			v->lnext = locals;
			locals = v;
		}
	}
	bind(v);
	sp->v = v;
	return sp;
}

// Sets what was just declared to val, if it's given
static Spec *setto(Spec *sp, Node *val) {
	Var *v = sp->v;
	if (val && (!v || v->ty->kind == TY_FUNC || v->ty->kind == TY_VLA || (depth && sp->ext))) die(val->tok, "this can't have a value");
	if (!v || v->ty->kind == TY_FUNC || v->ty->kind == TY_VLA) return sp;
	if (val && v->defined) die(v->tok, "%s is defined twice", v->name->s);
	Init *in = val ? initfor(v->ty, val) : NULL;
	if (in) v->ty = in->ty;
	if (v->kind == V_LOCAL) {
		if (in) sp->code = add(sp->code, exprstmt(initlocal(v, in, v->tok), v->tok));
		if (!complete(v->ty)) die(v->tok, "%s has a type that isn't complete", v->name->s);
	} else if (in || (depth && !sp->ext)) define(v, in, v->tok);
	else if (!sp->ext && !v->defined && !v->body) {
		// defined at the end of the file, if nothing else does
		v->body = node(S_EXPR, NULL, v->tok);
		v->lnext = tentative;
		tentative = v;
	}
	return sp;
}

static Node *startloop(Tok *t) {
	Node *n = node(S_LOOP, NULL, t);
	n->cnext = curloop;
	n->v = nvla;
	return curloop = n;
}
static Node *endloop(Node *n, Node *cond, Node *body) {
	curloop = n->cnext;
	n->a = cond;
	n->b = body;
	n->sj = cond && cond->sj;
	n->vla = nvla != n->v;
	return n;
}

// The loop has what comes before it in d
static Node *endfor(Node *n, Node *cond, Node *step, Node *body) {
	leave();
	endloop(n, cond, body)->c = step;
	return n->d ? owns(block(add(n->d, n), n->tok)) : n;
}

static Node *condition(Node *c) {
	c = test(c);
	c->sj = sawsj;
	sawsj = false;
	return c;
}

static Node *startswitch(Node *c, Tok *t) {
	if (!isint(c->ty)) die(t, "switch needs a whole number");
	c = condition(c);
	Node *n = wrap(S_SWITCH, NULL, cast(c, promote(c->ty)), t);
	n->sj = c->sj;
	n->cnext = curswitch;
	return curswitch = n;
}
static Node *endswitch(Node *n, Node *body) {
	curswitch = n->cnext;
	n->b = body;
	// they were put in front, so turn them round
	Node *r = NULL;
	for (Node *c = n->cases, *x; c; c = x) { x = c->cnext; c->cnext = r; r = c; }
	n->cases = r;
	// plain when all cases are right in its block
	int ncase = 0, direct = 0;
	for (Node *c = r; c; c = c->cnext) ncase++;
	bool isblock = body && body->k == S_BLOCK;
	for (Node *b = isblock ? body->a : body; b; b = isblock ? b->next : NULL)
		for (Node *c = b; c && (c->k == S_CASE || c->k == S_LABEL); c = c->a) direct += c->k == S_CASE;
	n->lab = ncase != direct;
	return n;
}
// case, or default with no v
static Node *addcase(Node *v, Tok *t) {
	Node *n = node(S_CASE, NULL, t);
	if (!curswitch) die(t, "'%s' isn't in a switch", t->s);
	n->op = !v;
	if (v) n->v = fit(curswitch->a->ty, constant(v));
	for (Node *c = curswitch->cases; c; c = c->cnext)
		if (c->op == n->op && c->v == n->v) die(t, "there are two of this case");
	n->cnext = curswitch->cases;
	return curswitch->cases = n;
}
static Node *addlabel(Tok *t) {
	Node *n = node(S_LABEL, NULL, t);
	for (Node *l = labels; l; l = l->cnext)
		if (l->tok->name == t->name) die(t, "there are two labels %s", t->s);
	n->cnext = labels;
	return labels = n;
}

static Node *jump(int k, Tok *t) {
	Node *n = node(k, NULL, t);
	if (k == S_GOTO) {
		n->cnext = gotos;
		gotos = n;
	} else if (!curloop && (k == S_CONTINUE || !curswitch)) die(t, "%s isn't in a loop%s", t->s, k == S_BREAK ? " or switch" : "");
	else if (k == S_CONTINUE) curloop->cont = true;
	return n;
}
static Node *returned(Node *e, Tok *t) {
	Node *n = node(S_RETURN, NULL, t);
	Type *r = curfn->ty->base;
	if (!e) {
		if (r->kind != TY_VOID) warn(t, "return has no value");
	} else if (r->kind != TY_VOID) n->a = convert(e, r, t);
	else if (e->ty->kind != TY_VOID) die(t, "a void function can't return a value");
	else n->b = e;
	n->sj = sawsj;
	sawsj = false;
	return n;
}

// Starts a function, whose params get their types from old if they come after it. Gives the code for its params
static Node *startfunc(Spec *sp, Var *v, Var *old) {
	Type *ty = v->ty;
	Tok *t = v->tok;
	if (!ty || ty->kind != TY_FUNC || sp->tdef) die(tok, "';' expected before '%s'", tok->s);
	Var *params = ty->params, *f = curfn = declare(sp, v)->v;
	if (f->defined) die(t, "%s is defined twice", f->name->s);
	f->defined = true;
	proto = f->ty;
	f->ty = ty;
	locals = NULL;
	labels = gotos = NULL;
	enter();
	for (Var *o = old; o; o = o->pnext) {
		Var *p = params;
		while (p && p->name != o->name) p = p->pnext;
		if (!p || !ty->old) die(o->tok, "this isn't a parameter");
		p->ty = isarr(o->ty) ? ptrto(o->ty->base) : o->ty;
	}
	Node *pre = NULL;
	for (Var *p = params; p; p = p->pnext) {
		if (!p->name) die(t, "a parameter has no name");
		if (!p->ty) p->ty = &tint;
		if (!complete(p->ty)) die(t, "%s has a type that isn't complete", p->name->s);
		bind(p);
		pre = add(pre, exprstmt(vlasizes(p->ty), t));
	}
	if (ty->base->kind != TY_VOID) size(ty->base);
	return pre;
}
static void endfunc(Node *body) {
	leave();
	for (Node *g = gotos; g; g = g->cnext) {
		for (g->a = labels; g->a && g->a->tok->name != g->tok->name; g->a = g->a->cnext) ;
		if (!g->a) die(g->tok, "there's no label %s", g->tok->s);
		g->a->uses++;
	}
	curfn->body = body;
	genfunc(curfn, locals, labels);
	// a prototype before it has more to check calls with
	if (!proto->old) curfn->ty = proto;
	curfn = NULL;
}
%}
%union { Tok *t; Node *n; Type *ty; Var *v; Spec *s; int i; }

%token <t> ID TYPE NUM STR SPEC WORD SU ENUM ALIGNAS ATOMIC IMPORT STATIC_ASSERT ELLIPSIS
%token <t> IF ELSE WHILE DO FOR SWITCH CASE DEFAULT BREAK CONTINUE GOTO RETURN GENERIC ASM BUILTIN VA_ARG OFFSETOF
%nonassoc IF
%nonassoc ELSE
%right <t> '=' ASSIGN
%right <t> '?' ':'
%left <t> OROR
%left <t> ANDAND
%left <t> '|'
%left <t> '^'
%left <t> '&'
%left <t> EQ
%left <t> REL
%left <t> SHIFT
%left <t> '+' '-'
%left <t> '*' DIV
%right <t> '!' '~' SIZEOF
%left <t> '(' '[' '.' ARROW INCDEC
%token <t> '{'
%type <n> e expr expr0 cond args args1 assocs off init list vals desigs desig eq stmt decl items body block lab labs loop for cond0 step fhead
%type <t> name spec
%type <ty> typename tag struct suffix
%type <v> declr inner direct tdirect params param ids enums olds
%type <s> pre specs members decls dl old
%type <i> quals
%start file
// after * quals, a qualifier or a typedef's name belongs to the same declarator
%expect 2
%%
file: | file ';' | file decl | file fhead body { endfunc(block(add($2, $3), tok)); } ;

name: ID | TYPE ;

e: ID { $$ = ident($1); }
	| NUM { $$ = isflo($1->ty) ? flo($1->f, $1->ty, $1) : num($1->v, $1->ty, $1); }
	| STR { $$ = varnode(strvar($1), $1); }
	| '(' expr ')' { $$ = $2; }
	| '(' typename ')' '{' list '}' { $$ = compound($2, $5, $1); }
	| GENERIC '(' e assocs ')' { $$ = generic($3, $4, $1); }
	| ASM '(' typename ',' STR args1 ')' { $$ = asmexpr($3, $5, $6, $1); }
	| BUILTIN '(' args ')' { $$ = builtin($1, $3); }
	| VA_ARG '(' e ',' typename ')' { $$ = vaarg($3, $5, $1); }
	| off ')' { $$ = cast(addrof($1, ptrto(&tvoid)), &tulong); }
	| e '[' expr ']' { $$ = pointed(binary(N_ADD, $1, $3, $2), $2); }
	| e '(' args ')' { $$ = call($1, $3, $2); }
	| e '.' name { $$ = member($1, $3, $2); }
	| e ARROW name { $$ = member(pointed($1, $2), $3, $2); }
	| e INCDEC { $$ = opassign($2->v, $1, num(1, &tint, $2), $2, true); }
	| INCDEC e %prec '!' { $$ = opassign($1->v, $2, num(1, &tint, $1), $1, false); }
	| '&' e %prec '!' { $$ = unary($1, $2); }
	| '*' e %prec '!' { $$ = unary($1, $2); }
	| '+' e %prec '!' { $$ = unary($1, $2); }
	| '-' e %prec '!' { $$ = unary($1, $2); }
	| '~' e { $$ = unary($1, $2); }
	| '!' e { $$ = unary($1, $2); }
	| SIZEOF e {
		if ($2->k == N_MEMBER && $2->mem->bit) die($1, "a bit-field has no size");
		$$ = sizeofnode($1, $2->ty);
	}
	| SIZEOF '(' typename ')' %prec '(' { $$ = sizeofnode($1, $3); }
	| '(' typename ')' e %prec '!' { $$ = casted($2, $4, $1); }
	| e '*' e { $$ = binary($2->v, $1, $3, $2); }
	| e DIV e { $$ = binary($2->v, $1, $3, $2); }
	| e '+' e { $$ = binary($2->v, $1, $3, $2); }
	| e '-' e { $$ = binary($2->v, $1, $3, $2); }
	| e SHIFT e { $$ = binary($2->v, $1, $3, $2); }
	| e REL e { $$ = binary($2->v, $1, $3, $2); }
	| e EQ e { $$ = binary($2->v, $1, $3, $2); }
	| e '&' e { $$ = binary($2->v, $1, $3, $2); }
	| e '^' e { $$ = binary($2->v, $1, $3, $2); }
	| e '|' e { $$ = binary($2->v, $1, $3, $2); }
	| e ANDAND e { $$ = logic($2->v, $1, $3, $2); }
	| e OROR e { $$ = logic($2->v, $1, $3, $2); }
	| e '?' expr ':' e %prec '?' { $$ = choose($1, $3, $5, $2); }
	| e '=' e { canset($1, $2); $$ = assign($1, convert($3, $1->ty, $2), $2); }
	| e ASSIGN e { $$ = opassign($2->v, $1, $3, $2, false); }
	;
expr: e | expr ',' e { $$ = comma(tovoid(rval($1)), rval($3)); } ;
expr0: { $$ = NULL; } | expr ;
cond: expr { $$ = condition($1); } ;
args: { $$ = NULL; } | e args1 { $$ = add(add(NULL, wrap(N_CAST, NULL, $1, $1->tok)), $2); } ;
args1: { $$ = NULL; } | args1 ',' e { $$ = add($1, wrap(N_CAST, NULL, $3, $3->tok)); } ;
assocs: { $$ = NULL; }
	| assocs ',' typename ':' e { $$ = add($1, wrap(N_CAST, $3, $5, $4)); }
	| assocs ',' DEFAULT ':' e { $$ = add($1, wrap(N_CAST, NULL, $5, $4)); } ;
off: OFFSETOF '(' typename ',' name { $$ = member(deref(num(0, ptrto($3), $1), $1), $5, $1); }
	| off '.' name { $$ = member($1, $3, $2); }
	| off '[' expr ']' { $$ = deref(binary(N_ADD, $1, $3, $2), $2); } ;

typename: specs { $$ = typename($1, NULL); } | specs declr { $$ = typename($1, $2); } ;
spec: SPEC
	| ALIGNAS '(' e ')' { $1->v = constant($3); $$ = $1; }
	| ALIGNAS '(' typename ')' { $1->v = alignof1($3); $$ = $1; }
	| IMPORT '(' STR ',' STR ')' ;
pre: spec { $$ = addspec(NULL, $1); } | pre spec { $$ = addspec($1, $2); } ;
tag: struct '}' { $$ = closetag($1); }
	| SU name { $$ = tagged($1, $2, yychar == ';'); }
	| enums '}' { $$ = &tint; }
	| enums ',' '}' { $$ = &tint; }
	| ENUM name { $$ = enumtag($2); }
	| ATOMIC '(' typename ')' { $$ = atomictype($3, $1); } ;
// once there's a type, a typedef's name is what's declared
specs: WORD { $$ = addtype(NULL, $1, NULL); }
	| TYPE { $$ = addtype(NULL, $1, $1->name->var->ty); }
	| tag { $$ = addtype(NULL, tok, $1); }
	| pre WORD { $$ = addtype($1, $2, NULL); }
	| pre TYPE { $$ = addtype($1, $2, $2->name->var->ty); }
	| pre tag { $$ = addtype($1, tok, $2); }
	| specs WORD { $$ = addtype($1, $2, NULL); }
	| specs spec { $$ = addspec($1, $2); } ;

struct: SU '{' { $$ = opentag($1, NULL); }
	| SU name '{' { $$ = opentag($1, $2); }
	| struct specs ';' { $2->in = $1; addmem($2, NULL, NULL); }
	| struct assert
	| members ';' { $$ = $1->in; } ;
members: struct specs declr eq { $$ = $2; $$->in = $1; addmem($$, $3, $4); }
	| struct specs ':' e { $$ = $2; $$->in = $1; addmem($$, NULL, $4); }
	| members ',' declr eq { addmem($1, $3, $4); }
	| members ',' ':' e { addmem($1, NULL, $4); } ;
// a bit-field's width
eq: { $$ = NULL; } | ':' e { $$ = $2; } ;
enums: newenum name { $$ = enumerator(NULL, $2, NULL); }
	| newenum name '=' e { $$ = enumerator(NULL, $2, $4); }
	| enums ',' name { $$ = enumerator($1, $3, NULL); }
	| enums ',' name '=' e { $$ = enumerator($1, $3, $5); } ;
newenum: ENUM '{'
	| ENUM name '{' {
		if ($2->name->tag && $2->name->tag->depth == depth) die($2, "%s is defined twice", $2->s);
		bindtag($2->name, newtype(TY_INT, NULL));
	} ;

declr: inner | tdirect ;
// in (), where a typedef's name starts a parameter
inner: direct
	| '*' quals { $$ = declarator(NULL, ptrq($2)); }
	| '*' quals declr { $$ = around($3, ptrq($2)); } ;
direct: ID { $$ = declarator($1, NULL); }
	| suffix { $$ = declarator(NULL, $1); }
	| '(' inner ')' { $$ = $2; }
	| direct suffix { $$ = around($1, $2); }
	| direct '(' enter ids ')' { $$ = around($1, functype($4, false, true)); } ;
tdirect: TYPE { $$ = declarator($1, NULL); } | tdirect suffix { $$ = around($1, $2); } ;
suffix: '[' quals ']' { $$ = arraytype($2, NULL); }
	| '[' quals e ']' { $$ = arraytype($2, $3); }
	| '[' quals '*' ']' { $$ = arraytype($2, NULL); $$->kind = TY_VLA; }
	| '(' enter ')' { $$ = functype(NULL, false, true); }
	| params ')' { $$ = functype($1, false, false); }
	| params ',' ELLIPSIS ')' { $$ = functype($1, true, false); } ;
quals: { $$ = 0; } | quals SPEC { $$ = $1 | $2->v; } ;
enter: { enter(); } ;
params: '(' enter param { $$ = $3; } | params ',' param { $$ = addvar($1, $3); } ;
param: specs { $$ = param($1, NULL); } | specs declr { $$ = param($1, $2); } ;
ids: ID { $$ = declarator($1, NULL); } | ids ',' ID { $$ = addvar($1, declarator($3, NULL)); } ;

init: e { $$ = wrap(N_COMMA, NULL, $1, $1->tok); }
	| '{' list '}' { $$ = node(N_COMMA, NULL, $1); $$->b = done($2); } ;
list: { $$ = NULL; } | vals | vals ',' ;
vals: init { $$ = add(NULL, $1); }
	| desigs '=' init { $3->c = done($1); $$ = add(NULL, $3); }
	| vals ',' init { $$ = add($1, $3); }
	| vals ',' desigs '=' init { $5->c = done($3); $$ = add($1, $5); } ;
desigs: desig { $$ = add(NULL, $1); } | desigs desig { $$ = add($1, $2); } ;
desig: '.' name { $$ = node(N_MEMBER, NULL, $2); } | '[' e ']' { $$ = node(N_DEREF, NULL, $1); $$->v = constant($2); } ;

assert: STATIC_ASSERT '(' e ',' STR ')' ';' { if (!constant($3)) die($1, "%s", $5->str); } ;
decl: assert { $$ = NULL; } | specs ';' { $$ = NULL; } | decls ';' { $$ = $1->code; } ;
decls: dl { $$ = setto($1, NULL); } | dl '=' init { $$ = setto($1, $3); } ;
dl: specs declr { $$ = declare($1, $2); } | decls ',' declr { $$ = declare($1, $3); } ;
fhead: specs declr olds '{' { $$ = startfunc($1, $2, $3); } ;
// the types of old style parameters
olds: { $$ = NULL; } | old ';' { $$ = $1->v; } ;
old: olds specs declr { $$ = $2; $3->ty = fill($3->ty, base($2)); $$->v = addvar($1, $3); }
	| old ',' declr { $3->ty = fill($3->ty, base($1)); $1->v = addvar($1->v, $3); } ;

// a label at the end of a block is an error, but a common one
body: items '}' | items labs '}' { $$ = add($1, $2); } ;
items: { $$ = NULL; } | items stmt { $$ = add($1, $2); } | items decl { $$ = add($1, $2); } ;
labs: lab | lab labs { $1->a = $2; } ;
lab: CASE e ':' { $$ = addcase($2, $1); }
	| DEFAULT ':' { $$ = addcase(NULL, $1); }
	| name ':' { $$ = addlabel($1); } ;
block: enter stmt { leave(); $$ = $2; } ;
cond0: { $$ = NULL; } | cond ;
step: expr0 {
	if (sawsj) die(tok, "setjmp can't be here");
	if ($1) $$ = rval($1);
} ;
loop: { $$ = startloop(tok); } ;
for: FOR loop '(' enter decl { $$ = $2; $$->d = $5; }
	| FOR loop '(' enter expr0 ';' { $$ = $2; $$->d = $5 ? add(NULL, exprstmt(rval($5), $1)) : NULL; } ;
stmt: '{' enter body { leave(); $$ = owns(block($3, $1)); }
	| ';' { $$ = NULL; }
	| expr ';' { $$ = exprstmt(rval($1), $1->tok); }
	| lab stmt { $1->a = $2; }
	| lab decl { $1->a = one($2); }
	| IF '(' cond ')' block %prec IF { $$ = wrap(S_IF, NULL, $3, $1); $$->sj = $3->sj; $$->b = $5; }
	| IF '(' cond ')' block ELSE block { $$ = wrap(S_IF, NULL, $3, $1); $$->sj = $3->sj; $$->b = $5; $$->c = $7; }
	| WHILE loop '(' cond ')' block { $$ = endloop($2, $4, $6); }
	| DO loop block WHILE '(' cond ')' ';' { $$ = endloop($2, $6, $3); $$->post = true; }
	| for cond0 ';' step ')' block { $$ = endfor($1, $2, $4, $6); }
	| SWITCH '(' expr ')' { $<n>$ = startswitch($3, $1); } block { $$ = endswitch($<n>5, $6); }
	| BREAK ';' { $$ = jump(S_BREAK, $1); }
	| CONTINUE ';' { $$ = jump(S_CONTINUE, $1); }
	| GOTO name ';' { $$ = jump(S_GOTO, $2); }
	| RETURN expr0 ';' { $$ = returned($2, $1); } ;
%%

// Each word the parser knows: its token, & a value for it
static const struct { char *s; int op, v; } words[] = {
	{ "return", RETURN }, { "if", IF }, { "else", ELSE }, { "for", FOR }, { "while", WHILE }, { "do", DO }, { "switch", SWITCH },
	{ "case", CASE }, { "default", DEFAULT }, { "break", BREAK }, { "continue", CONTINUE }, { "goto", GOTO },
	{ "sizeof", SIZEOF }, { "_Alignof", SIZEOF, 1 }, { "_Generic", GENERIC }, { "__asm__", ASM },
	{ "__builtin_va_arg", VA_ARG }, { "__builtin_offsetof", OFFSETOF }, { "__builtin_va_start", BUILTIN },
	{ "__builtin_setjmp", BUILTIN }, { "__builtin_alloca", BUILTIN }, { "__builtin_nan", BUILTIN }, { "__builtin_inf", BUILTIN },
	{ "__builtin_complex", BUILTIN }, { "__builtin_cimag", BUILTIN }, { "_Complex", WORD, COMPLEX },
	{ "void", WORD, VOID }, { "_Bool", WORD, BOOL }, { "char", WORD, CHAR }, { "short", WORD, SHORT }, { "int", WORD, INT },
	{ "long", WORD, LONG }, { "float", WORD, FLOAT }, { "double", WORD, DOUBLE }, { "signed", WORD, SIGNED }, { "unsigned", WORD, UNSIGNED },
	{ "struct", SU }, { "union", SU }, { "enum", ENUM }, { "typedef", SPEC }, { "static", SPEC }, { "extern", SPEC }, { "register", SPEC },
	{ "auto", SPEC }, { "inline", SPEC }, { "_Noreturn", SPEC }, { "_Thread_local", SPEC }, { "const", SPEC, Q_CONST },
	{ "volatile", SPEC, Q_VOLATILE }, { "restrict", SPEC, Q_RESTRICT }, { "_Atomic", SPEC, Q_ATOMIC }, { "_Alignas", ALIGNAS }, { "_Import", IMPORT },
	{ "__builtin_atomic_add", BUILTIN }, { "__builtin_atomic_sub", BUILTIN }, { "__builtin_atomic_or", BUILTIN }, { "__builtin_atomic_xor", BUILTIN },
	{ "__builtin_atomic_and", BUILTIN }, { "__builtin_atomic_swap", BUILTIN }, { "__builtin_atomic_cas", BUILTIN }, { "__builtin_atomic_lockfree", BUILTIN },
	{ "_Static_assert", STATIC_ASSERT }
};

static Tok *next;

int yylex(void) {
	Tok *t = tok = yylval.t = next;
	if (t->kind == T_EOF) return 0;
	lexed(t);
	next = t->next;
	if (t->kind == T_NUM) return NUM;
	if (t->kind == T_STR) return STR;
	if (t->kind == T_ID) {
		Name *n = t->name;
		t->op = n->op;
		t->v = n->v;
		if (!t->op) return n->var && n->var->kind == V_TYPEDEF ? TYPE : ID;
		if (t->op == SPEC && next->op == '(' && !strcmp(t->s, "_Atomic")) return ATOMIC;
	}
	return t->op ? t->op : 1; // 1 is no token
}

void yyerror(const char *s) { die(tok, "%s", s); }

static bool takes(int state, int t) {
	int n = yypact[state] + YYTRANSLATE(t);
	return n >= 0 && n <= YYLAST && yycheck[n] == YYTRANSLATE(t) && yytable[n];
}

// Says what could have come instead of tok
static void syntax(int state) {
	const char *s = tok->kind == T_EOF ? "end of file" : tok->s;
	if (takes(state, NUM)) die(tok, "expression expected before '%s'", s);
	if (takes(state, ID)) die(tok, "name expected before '%s'", s);
	if (takes(state, WORD)) die(tok, yychar == ID ? "'%s' isn't a type" : "type expected before '%s'", s);
	for (const char *c = ";)]}:({="; *c; c++)
		if (takes(state, *c)) die(tok, "'%c' expected before '%s'", *c, s);
	die(tok, "'%s' can't be here", s);
}

void parse(Tok *t, Unit *u) {
	for (int i = 0; i < (int)(sizeof words / sizeof *words); i++) {
		Name *n = name(words[i].s);
		n->op = words[i].op;
		n->v = words[i].v;
	}
	unit = u;
	next = t;
	depth = 0;
	yyparse();
	for (Var *v = tentative; v; v = v->lnext) {
		if (v->defined) continue;
		if (v->ty->kind == TY_ARRAY && v->ty->len < 0) v->ty = arrayof(v->ty->base, 1);
		tok = v->body->tok;
		define(v, NULL, tok);
	}
	// the next file starts clean
	for (; scope; scope = scope->snext) scope->name->var = NULL;
	for (; tags; tags = tags->next) tags->name->tag = NULL;
	tentative = strings = libfuncs = NULL;
}
