// The parser. It checks types & builds a tree for each function, folding constants on the way.
// Things at file scope go straight to the unit
#include "c17.h"

Type tvoid = { TY_VOID }, tbool = { TY_BOOL, .uns = true }, tchar = { TY_CHAR, .plain = true }, tschar = { TY_CHAR },
	tuchar = { TY_CHAR, .uns = true }, tshort = { TY_SHORT }, tushort = { TY_SHORT, .uns = true }, tint = { TY_INT },
	tuint = { TY_INT, .uns = true }, tlong = { TY_LONG }, tulong = { TY_LONG, .uns = true }, tllong = { TY_LLONG },
	tullong = { TY_LLONG, .uns = true }, tfloat = { TY_FLOAT }, tdouble = { TY_DOUBLE }, tldouble = { TY_LDOUBLE };

static Tok *tok;
static Var *scope;      // what's declared in this scope, by snext
static int depth;
static Var *locals, *curfn;
static Node *labels;    // S_LABEL nodes, by cnext
static Node *gotos;
static Node *curswitch, *curloop;
static bool inloop, inswitch, sawsj, sawvla;
static int nanon;

// A tag's binding, to put back at the end of its scope
typedef struct TagUse { struct TagUse *next; Name *name; Type *was; int depth; } TagUse;
static TagUse *tags;

static bool is(const char *s) { return !strcmp(tok->s, s) && (tok->kind == T_PUNCT || tok->kind == T_KW); }
static bool nextis(const char *s) { return !strcmp(tok->next->s, s) && tok->next->kind == T_PUNCT; }
static bool eat(const char *s) {
	if (!is(s)) return false;
	tok = tok->next;
	return true;
}
static void need(const char *s) {
	if (!eat(s)) die(tok, "'%s' expected before '%s'", s, tok->kind == T_EOF ? "end of file" : tok->s);
}

// Types

bool isint(Type *t) { return t->kind >= TY_BOOL && t->kind <= TY_LLONG; }
bool isflo(Type *t) { return t->kind >= TY_FLOAT && t->kind <= TY_LDOUBLE; }
bool isagg(Type *t) { return t->kind == TY_STRUCT || t->kind == TY_UNION; }
static bool isnum(Type *t) { return t->kind >= TY_BOOL && t->kind <= TY_LDOUBLE; }
static bool isarr(Type *t) { return t->kind == TY_ARRAY || t->kind == TY_VLA; }
static bool isptr(Type *t) { return t->kind == TY_PTR; }
bool isscalar(Type *t) { return isnum(t) || isptr(t); }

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

static Type *common(Type *a, Type *b) {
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

static Node *cast(Node *n, Type *ty) {
	Type *f = n->ty;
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
static Node *rval(Node *n) {
	if (isarr(n->ty)) return addrof(n, ptrto(n->ty->base));
	if (n->ty->kind == TY_FUNC) return addrof(n, ptrto(n->ty));
	return n;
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
	i = isk(s) && s->v == 1 ? i : bin(N_MUL, &tint, i, s);
	if (k == N_SUB && isk(i)) { k = N_ADD; i = num(-i->v, &tint, i->tok); }
	return bin(k, qual(p->ty, 0), p, i);
}

static void badop(Tok *t) { die(t, "'%s' can't take values of these types", t->s); }

static Node *binary(int k, Node *a, Node *b, Tok *t) {
	a = rval(a);
	b = rval(b);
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
	if (isagg(ty) || isagg(f)) {
		if (!isagg(ty) || !isagg(f) || ty->body != f->body) die(at, "can't convert between these types");
		return n;
	}
	if (f->kind == TY_VOID || ty->kind == TY_VOID) die(at, "void has no value");
	if (isptr(ty) && isptr(f)) {
		Type *a = ty->base, *b = f->base;
		if (isnull(n)) ;
		else if (!same(a, b, true) && a->kind != TY_VOID && b->kind != TY_VOID) {
			// char & unsigned char are mixed a lot, so only others are told of
			if (a->kind != TY_CHAR || b->kind != TY_CHAR) warn(at, "pointer to a different type");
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

static Node *assign(Node *l, Node *r, Tok *t) {
	Node *n = node(N_ASSIGN, qual(l->ty, 0), t);
	n->a = l;
	n->b = r;
	return n;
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

static Node *opassign(int k, Node *l, Node *r, Tok *t, bool post) {
	canset(l, t);
	r = rval(r);
	Node *n = node(N_OPASSIGN, qual(l->ty, 0), t);
	n->op = k;
	n->a = l;
	n->post = post;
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

static void enter(void) {
	depth++;
}

static void leave(void) {
	for (; scope && scope->depth == depth; scope = scope->snext) scope->name->var = scope->outer;
	for (; tags && tags->depth == depth; tags = tags->next) tags->name->tag = tags->was;
	depth--;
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

// Expressions

static Node *expr(void);
static Node *assignexpr(void);
static Node *condexpr(void);
static Node *unaryexpr(void);
static Type *typename(void);
static Node *compound(Type *ty, Tok *t);

static bool istype(Tok *t) {
	if (t->kind == T_KW) return t->name->kw == 2;
	return t->kind == T_ID && t->name->var && t->name->var->kind == V_TYPEDEF;
}

static i64 constant(void) {
	Tok *t = tok;
	Node *n = condexpr();
	if (!isk(n) || !isint(n->ty)) die(t, "constant expected");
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

static Node *member(Node *n, Tok *t) {
	if (tok->kind != T_ID) die(tok, "member name expected");
	if (!isagg(n->ty)) die(t, "this isn't a struct or union");
	size(n->ty);
	Name *name = tok->name;
	for (;;) {
		Mem *m = findmem(n->ty, name);
		if (!m) die(tok, "there's no member %s", name->s);
		Node *x = node(N_MEMBER, qual(m->ty, m->ty->q | n->ty->q), t);
		if (isarr(m->ty) && n->ty->q) x->ty = qual(m->ty, n->ty->q);
		x->a = n;
		x->mem = m;
		n = x;
		if (m->name) break;
	}
	tok = tok->next;
	return n;
}

static Node *call(Node *f, Tok *t) {
	f = rval(f);
	if (!isptr(f->ty) || f->ty->base->kind != TY_FUNC) die(t, "this isn't a function");
	Type *ft = f->ty->base;
	if (ft->base->kind != TY_VOID) size(ft->base);
	Node *n = node(N_CALL, qual(ft->base, 0), t), head = {0}, *cur = &head;
	n->a = f;
	Var *p = ft->params;
	while (!is(")")) {
		if (cur != &head) need(",");
		Tok *at = tok;
		Node *a = assignexpr();
		if (p) {
			a = convert(a, p->ty, at);
			// it's defined with no prototype, so it gets what one that's only declared would
			if (ft->old && a->ty->kind == TY_FLOAT) a = cast(a, &tdouble);
			p = p->pnext;
		} else {
			if (!ft->va && !ft->old) die(at, "too many args");
			a = rval(a);
			if (a->ty->kind == TY_VOID) die(at, "void has no value");
			if (a->ty->kind == TY_FLOAT) a = cast(a, &tdouble);
			else if (!isagg(a->ty)) a = cast(a, promote(a->ty));
		}
		// its own node, as next links the args
		Node *w = node(N_CAST, a->ty, at);
		w->a = a;
		cur = cur->next = w;
	}
	if (p) die(tok, "too few args");
	need(")");
	n->b = head.next;
	return n;
}

static const struct { const char *name; Type *ret, *a, *b, *c; int op; } builtins[] = {
	{ "fabs", &tdouble, &tdouble, 0, 0, 0x99 }, { "ceil", &tdouble, &tdouble, 0, 0, 0x9b }, { "floor", &tdouble, &tdouble, 0, 0, 0x9c },
	{ "trunc", &tdouble, &tdouble, 0, 0, 0x9d }, { "rint", &tdouble, &tdouble, 0, 0, 0x9e }, { "sqrt", &tdouble, &tdouble, 0, 0, 0x9f },
	{ "copysign", &tdouble, &tdouble, &tdouble, 0, 0xa6 }, { "clz", &tint, &tuint, 0, 0, 0x67 }, { "ctz", &tint, &tuint, 0, 0, 0x68 },
	{ "popcount", &tint, &tuint, 0, 0, 0x69 }, { "clzll", &tllong, &tullong, 0, 0, 0x79 }, { "ctzll", &tllong, &tullong, 0, 0, 0x7a },
	{ "bits", &tullong, &tdouble, 0, 0, 0xbd }, { "frombits", &tdouble, &tullong, 0, 0, 0xbf },
	{ "fbits", &tuint, &tfloat, 0, 0, 0xbc }, { "ffrombits", &tfloat, &tuint, 0, 0, 0xbe },
	{ "memsize", &tint, 0, 0, 0, 0x3f }, { "memgrow", &tint, &tint, 0, 0, 0x40 }, { "trap", &tvoid, 0, 0, 0, 0 },
	{ "throw", &tvoid, &tint, 0, 0, 8 }, { "memcpy", &tvoid, &tint, &tint, &tint, 0xfc0a }, { "memset", &tvoid, &tint, &tint, &tint, 0xfc0b },
	{ 0 }
};

static Node *builtin(Tok *t) {
	char *s = t->s + 10;
	need("(");
	Node *n;
	if (!strcmp(s, "va_start")) {
		if (!curfn || !curfn->ty->va) die(t, "va_start needs a function with ...");
		Node *ap = assignexpr();
		if (eat(",")) assignexpr();
		canset(ap, t);
		n = assign(ap, node(N_VAPTR, ap->ty, t), t);
	} else if (!strcmp(s, "va_arg")) {
		// each arg takes 8 bytes. A struct's has its address
		Node *ap = assignexpr();
		need(",");
		Type *ty = typename();
		Node *p = opassign(N_ADD, ap, num(8, &tint, t), t, true);
		bool agg = isagg(ty);
		n = deref(cast(p, ptrto(agg ? ptrto(ty) : ty)), t);
		if (agg) n = deref(n, t);
	} else if (!strcmp(s, "setjmp")) {
		n = node(N_SETJMP, &tint, t);
		n->a = convert(assignexpr(), ptrto(&tint), t);
		n->var = name("__sjid")->var;
		if (!n->var || !curfn) die(t, "setjmp needs <setjmp.h>");
		sawsj = true;
	} else if (!strcmp(s, "offsetof")) {
		Type *ty = typename();
		need(",");
		n = member(deref(num(0, ptrto(ty), t), t), t);
		for (;;) {
			if (eat(".")) n = member(n, t);
			else if (eat("[")) { n = deref(binary(N_ADD, n, expr(), t), t); need("]"); }
			else break;
		}
		n = cast(addrof(n, ptrto(&tvoid)), &tulong);
	} else if (!strcmp(s, "nan")) n = flo(strtod("nan", NULL), &tfloat, t);
	else if (!strcmp(s, "inf")) n = flo(strtod("inf", NULL), &tfloat, t);
	else if (!strcmp(s, "alloca")) {
		n = node(N_ALLOCA, ptrto(&tvoid), t);
		n->a = convert(assignexpr(), &tint, t);
	} else {
		int i = 0;
		while (builtins[i].name && strcmp(builtins[i].name, s)) i++;
		if (!builtins[i].name) die(t, "%s isn't known", t->s);
		n = node(N_BUILTIN, builtins[i].ret, t);
		n->op = builtins[i].op;
		Type *ty[3] = { builtins[i].a, builtins[i].b, builtins[i].c };
		Node **to[3] = { &n->a, &n->b, &n->c };
		for (int j = 0; j < 3 && ty[j]; j++) {
			if (j) need(",");
			*to[j] = cast(rval(assignexpr()), ty[j]);
		}
	}
	need(")");
	return n;
}

static Node *generic(Tok *t) {
	need("(");
	Node *c = rval(assignexpr()), *r = NULL, *def = NULL;
	Type *ct = qual(c->ty, 0);
	while (eat(",")) {
		Type *ty = NULL;
		if (!eat("default")) ty = typename();
		need(":");
		Node *n = assignexpr();
		if (!ty) def = n;
		else if (same(ty, ct, false)) r = n;
	}
	need(")");
	if (!r) r = def;
	if (!r) die(t, "_Generic has nothing for this type");
	return r;
}

static Node *primary(void) {
	Tok *t = tok;
	if (eat("(")) {
		Node *n = expr();
		need(")");
		return n;
	}
	tok = tok->next;
	switch (t->kind) {
	case T_NUM:
		return isflo(t->ty) ? flo(t->f, t->ty, t) : num(t->v, t->ty, t);
	case T_STR:
		return varnode(strvar(t), t);
	case T_ID: {
		Var *v = t->name->var;
		if (!strncmp(t->s, "__builtin_", 10)) return builtin(t);
		if (!v) {
			if (is("(")) die(t, "%s isn't declared. A header may be missing", t->s);
			die(t, "%s isn't declared", t->s);
		}
		if (v->kind == V_TYPEDEF) die(t, "%s is a type", t->s);
		if (v->kind == V_ENUM) return num(v->v, &tint, t);
		if (v->ty->kind == TY_VLA) return v->body;
		return varnode(v, t);
	}
	case T_KW:
		if (!strcmp(t->s, "_Generic")) return generic(t);
	}
	die(t, "expression expected before '%s'", t->kind == T_EOF ? "end of file" : t->s);
}

static Node *postfix(Node *n) {
	for (;;) {
		Tok *t = tok;
		if (eat("[")) {
			Node *i = expr();
			need("]");
			Node *p = binary(N_ADD, n, i, t);
			if (!isptr(p->ty)) die(t, "this isn't an array");
			n = deref(p, t);
		} else if (eat("(")) n = call(n, t);
		else if (eat(".")) n = member(n, t);
		else if (eat("->")) {
			n = rval(n);
			if (!isptr(n->ty)) die(t, "-> needs a pointer");
			n = member(deref(n, t), t);
		} else if (eat("++")) n = opassign(N_ADD, n, num(1, &tint, t), t, true);
		else if (eat("--")) n = opassign(N_SUB, n, num(1, &tint, t), t, true);
		else return n;
	}
}

static Node *notnode(Node *n, Tok *t) {
	if (isk(n)) return num(!truth(n), &tint, t);
	Node *x = node(N_NOT, &tint, t);
	x->a = n;
	return x;
}

static Node *castexpr(void) {
	if (!is("(") || !istype(tok->next)) return unaryexpr();
	Tok *t = tok;
	tok = tok->next;
	Type *ty = typename();
	need(")");
	if (is("{")) return postfix(compound(ty, t));
	Node *vs = vlasizes(ty);
	Node *n = rval(castexpr());
	if (ty->kind == TY_VOID) return tovoid(n);
	if (!isscalar(ty) || !isscalar(n->ty)) die(t, "only numbers & pointers can be cast");
	if ((isptr(ty) && isflo(n->ty)) || (isptr(n->ty) && isflo(ty))) die(t, "a pointer & a float can't be cast");
	n = cast(n, qual(ty, 0));
	return comma(vs, n);
}

static Node *unaryexpr(void) {
	Tok *t = tok;
	if (t->kind == T_PUNCT) {
		if (eat("++")) return opassign(N_ADD, unaryexpr(), num(1, &tint, t), t, false);
		if (eat("--")) return opassign(N_SUB, unaryexpr(), num(1, &tint, t), t, false);
		if (eat("&")) {
			Node *n = castexpr();
			if (n->ty->kind == TY_FUNC) return rval(n);
			if (!islval(n)) die(t, "this has no address");
			if (n->k == N_MEMBER && n->mem->bit) die(t, "a bit-field has no address");
			return addrof(n, ptrto(n->ty));
		}
		if (eat("*")) {
			Node *n = rval(castexpr());
			if (!isptr(n->ty)) die(t, "* needs a pointer");
			if (n->ty->base->kind == TY_FUNC) return n;
			return deref(n, t);
		}
		if (eat("+")) {
			Node *n = scalar(castexpr());
			if (!isnum(n->ty)) badop(t);
			return cast(n, promote(n->ty));
		}
		if (eat("-")) {
			Node *n = scalar(castexpr());
			if (!isnum(n->ty)) badop(t);
			n = cast(n, promote(n->ty));
			if (isk(n)) return isflo(n->ty) ? flo(-n->f, n->ty, t) : num(-(u64)n->v, n->ty, t);
			Node *x = node(N_NEG, n->ty, t);
			x->a = n;
			return x;
		}
		if (eat("~")) {
			Node *n = scalar(castexpr());
			if (!isint(n->ty)) badop(t);
			n = cast(n, promote(n->ty));
			return bin(N_XOR, n->ty, n, num(-1, n->ty, t));
		}
		if (eat("!")) return notnode(scalar(castexpr()), t);
	}
	if (is("sizeof") || is("_Alignof")) {
		bool sz = is("sizeof");
		tok = tok->next;
		Type *ty;
		Node *vs = NULL;
		if (is("(") && istype(tok->next)) {
			tok = tok->next;
			ty = typename();
			need(")");
			if (is("{")) ty = postfix(compound(ty, t))->ty;
			else vs = vlasizes(ty);
		} else {
			bool sj = sawsj;
			Node *n = unaryexpr();
			sawsj = sj;
			if (n->k == N_MEMBER && n->mem->bit) die(t, "a bit-field has no size");
			ty = n->ty;
		}
		if (!sz) { size(isarr(ty) ? ty->base : ty); return num(alignof1(ty), &tulong, t); }
		return comma(vs, cast(sizenode(ty, t), &tulong));
	}
	return postfix(primary());
}

static int prec(const char *s, int *k) {
	static const struct { char s[3]; char p, k; } ops[] = {
		{ "||", 1, N_LOR }, { "&&", 2, N_LAND }, { "|", 3, N_OR }, { "^", 4, N_XOR }, { "&", 5, N_AND }, { "==", 6, N_EQ }, { "!=", 6, N_NE },
		{ "<", 7, N_LT }, { "<=", 7, N_LE }, { ">", 7, N_GT }, { ">=", 7, N_GE }, { "<<", 8, N_SHL }, { ">>", 8, N_SHR },
		{ "+", 9, N_ADD }, { "-", 9, N_SUB }, { "*", 10, N_MUL }, { "/", 10, N_DIV }, { "%", 10, N_MOD }
	};
	for (int i = 0; i < (int)(sizeof ops / sizeof *ops); i++)
		if (!strcmp(ops[i].s, s)) {
			*k = ops[i].k;
			return ops[i].p;
		}
	return 0;
}

static Node *binexpr(int min) {
	Node *a = castexpr();
	for (;;) {
		Tok *t = tok;
		int k, p = t->kind == T_PUNCT ? prec(t->s, &k) : 0;
		if (!p || p <= min) return a;
		tok = tok->next;
		Node *b = binexpr(p);
		if (k == N_LAND || k == N_LOR) {
			a = scalar(a);
			b = scalar(b);
			if (isk(a)) {
				if (truth(a) == (k == N_LOR)) { a = num(k == N_LOR, &tint, t); continue; }
				if (isk(b)) { a = num(truth(b), &tint, t); continue; }
			}
			Node *n = node(k, &tint, t);
			n->a = a;
			n->b = b;
			a = n;
		} else a = binary(k, a, b, t);
	}
}

static Node *condexpr(void) {
	Node *c = binexpr(0);
	Tok *t = tok;
	if (!eat("?")) return c;
	c = scalar(c);
	Node *a = rval(expr());
	need(":");
	Node *b = rval(condexpr());
	Type *ty;
	if (isnum(a->ty) && isnum(b->ty)) ty = common(a->ty, b->ty);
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
	if (isscalar(ty)) { a = cast(a, ty); b = cast(b, ty); }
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

static Node *assignexpr(void) {
	static const char *const ops[] = { "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>=", 0 };
	static const char of[] = { N_ADD, N_SUB, N_MUL, N_DIV, N_MOD, N_AND, N_OR, N_XOR, N_SHL, N_SHR };
	Node *l = condexpr();
	Tok *t = tok;
	if (t->kind != T_PUNCT) return l;
	if (eat("=")) {
		canset(l, t);
		Node *r = convert(assignexpr(), l->ty, t);
		return assign(l, r, t);
	}
	for (int i = 0; ops[i]; i++)
		if (eat(ops[i])) return opassign(of[i], l, assignexpr(), t, false);
	return l;
}

static Node *expr(void) {
	Node *n = assignexpr();
	while (is(",")) {
		tok = tok->next;
		Node *b = rval(assignexpr());
		n = comma(tovoid(rval(n)), b);
	}
	return n;
}

// Declarations

typedef struct { bool tdef, stat, ext, inl, noret, reg; int align; char *mod, *field; } Spec;

static Type *declarator(Type *ty, Name **nm, Var **params);
static Type *declspec(Spec *sp);
static void staticassert(void);

static void members(Type *ty) {
	Body *b = ty->body;
	Mem *list = NULL, **end = &list;
	bool uni = ty->kind == TY_UNION;
	int align = 1, sz = 0;
	i64 bits = 0; // where the next member may start
	while (!eat("}")) {
		if (is("_Static_assert")) { staticassert(); continue; }
		Spec sp = {0};
		Type *base = declspec(&sp);
		bool first = true;
		if (is(";") && !isagg(base)) die(tok, "member name expected");
		do {
			Mem *m = mk(sizeof *m);
			m->ty = base;
			if (!is(";") && !is(":")) m->ty = declarator(base, &m->name, NULL);
			else if (is(";") && !first) die(tok, "member name expected");
			first = false;
			if (m->name)
				for (Mem *o = list; o; o = o->next)
					if (o->name == m->name || (!o->name && isagg(o->ty) && findmem(o->ty, m->name))) die(tok, "there are two members %s", m->name->s);
			Tok *t = tok;
			if (b->flex) die(t, "an array with no length must be last");
			if (m->ty->kind == TY_ARRAY && m->ty->len < 0) {
				if (uni || !list) die(t, "this array needs a length");
				b->flex = true;
				m->ty = arrayof(m->ty->base, 0);
			} else if (m->ty->kind == TY_VLA || !complete(m->ty)) die(t, "a member can't have this type");
			int al = m->align = sp.align > alignof1(m->ty) ? sp.align : alignof1(m->ty), n = size(m->ty);
			if (eat(":")) {
				if (!isint(m->ty)) die(t, "a bit-field must be a whole number");
				m->bit = true;
				m->width = constant();
				if (m->width < 0 || m->width > (m->ty->kind == TY_BOOL ? 1 : n * 8) || (!m->width && m->name)) die(t, "bad bit-field width");
				if (uni) bits = 0;
				// one doesn't cross a boundary of its type
				if (!m->width || bits / (n * 8) != (bits + m->width - 1) / (n * 8)) bits = (bits + n * 8 - 1) / (n * 8) * (n * 8);
				m->off = bits / (n * 8) * n;
				m->bitoff = bits % (n * 8);
				bits += m->width;
				if (!m->name) al = 1;
			} else {
				if (uni) bits = 0;
				i64 at = ((bits + 7) / 8 + al - 1) / al * al;
				m->off = at;
				bits = (at + n) * 8;
			}
			if (bits / 8 > 0x7fffffff) die(t, "struct is too large");
			if (al > align) align = al;
			if ((bits + 7) / 8 > sz) sz = (bits + 7) / 8;
			if (m->name || isagg(m->ty)) { *end = m; end = &m->next; }
		} while (eat(","));
		need(";");
	}
	b->mem = list;
	b->align = align;
	b->size = (sz + align - 1) / align * align;
	b->done = true;
}

static Type *structspec(int kind) {
	Name *n = NULL;
	Tok *t = tok;
	if (tok->kind == T_ID) { n = tok->name; tok = tok->next; }
	else if (!is("{")) die(tok, "struct name or { expected");
	Type *ty = n ? n->tag : NULL;
	bool own = is("{") || is(";");
	if (!ty || (own && ty->depth != depth)) {
		ty = newtype(kind, NULL);
		ty->body = mk(sizeof *ty->body);
		ty->body->name = n;
		ty->body->align = 1;
		if (n) bindtag(n, ty);
	} else if (ty->kind != kind) die(t, "%s is another kind of tag", n->s);
	if (eat("{")) {
		if (ty->body->done) die(t, "struct %s is defined twice", n->s);
		members(ty);
	}
	return ty;
}

static Type *enumspec(void) {
	Name *n = NULL;
	if (tok->kind == T_ID) { n = tok->name; tok = tok->next; }
	else if (!is("{")) die(tok, "enum name or { expected");
	if (!is("{")) {
		if (!n->tag || n->tag->kind != TY_INT) die(tok, "enum %s isn't defined", n->s);
		return &tint;
	}
	tok = tok->next;
	if (n) {
		if (n->tag && n->tag->depth == depth) die(tok, "%s is defined twice", n->s);
		bindtag(n, newtype(TY_INT, NULL));
	}
	i64 v = 0;
	while (!eat("}")) {
		if (tok->kind != T_ID) die(tok, "name expected");
		Name *c = tok->name;
		tok = tok->next;
		if (eat("=")) v = constant();
		if (v != (int)v) die(tok, "%s doesn't fit in an int", c->s);
		if (c->var && c->var->depth == depth) die(tok, "%s is declared twice", c->s);
		Var *e = newvar(c, &tint, V_ENUM);
		e->v = v++;
		bind(e);
		if (!is("}")) need(",");
	}
	return &tint;
}

// Specifiers, as static const int
static Type *declspec(Spec *sp) {
	enum { VOID = 1, BOOL = 4, CHAR = 16, SHORT = 64, INT = 256, LONG = 1024, FLOAT = 4096, DOUBLE = 1 << 14, SIGNED = 1 << 16, UNSIGNED = 1 << 18, OTHER = 1 << 20 };
	int c = 0, q = 0;
	Type *ty = NULL;
	Tok *at = tok;
	while (istype(tok)) {
		Tok *t = tok;
		if (t->kind == T_ID) {
			if (c) break;
			ty = t->name->var->ty;
			c = OTHER;
			tok = tok->next;
			continue;
		}
		tok = tok->next;
		const char *s = t->s;
		int add = 0;
		if (!strcmp(s, "typedef")) sp->tdef = true;
		else if (!strcmp(s, "static")) sp->stat = true;
		else if (!strcmp(s, "extern")) sp->ext = true;
		else if (!strcmp(s, "register")) sp->reg = true;
		else if (!strcmp(s, "auto") || !strcmp(s, "_Thread_local")) ;
		else if (!strcmp(s, "inline")) sp->inl = true;
		else if (!strcmp(s, "_Noreturn")) sp->noret = true;
		else if (!strcmp(s, "const")) q |= Q_CONST;
		else if (!strcmp(s, "volatile")) q |= Q_VOLATILE;
		else if (!strcmp(s, "restrict")) q |= Q_RESTRICT;
		else if (!strcmp(s, "_Atomic")) {
			if (!eat("(")) continue;
			if (c) die(t, "two types");
			ty = typename();
			need(")");
			c = OTHER;
		} else if (!strcmp(s, "_Alignas")) {
			need("(");
			i64 a = istype(tok) ? alignof1(typename()) : constant();
			if (a < 0 || a > 65536 || (a & (a - 1))) die(t, "bad alignment");
			if (a > sp->align) sp->align = a;
			need(")");
		} else if (!strcmp(s, "_Import")) {
			// a function waxos gives: _Import("module", "name")
			need("(");
			if (tok->kind == T_STR) { sp->mod = tok->str; tok = tok->next; }
			need(",");
			if (tok->kind == T_STR) { sp->field = tok->str; tok = tok->next; }
			need(")");
		} else if (!strcmp(s, "struct") || !strcmp(s, "union") || !strcmp(s, "enum")) {
			if (c) die(t, "two types");
			ty = s[0] == 'e' ? enumspec() : structspec(s[0] == 's' ? TY_STRUCT : TY_UNION);
			c = OTHER;
		} else if (!strcmp(s, "void")) add = VOID;
		else if (!strcmp(s, "_Bool")) add = BOOL;
		else if (!strcmp(s, "char")) add = CHAR;
		else if (!strcmp(s, "short")) add = SHORT;
		else if (!strcmp(s, "int")) add = INT;
		else if (!strcmp(s, "long")) add = LONG;
		else if (!strcmp(s, "float")) add = FLOAT;
		else if (!strcmp(s, "double")) add = DOUBLE;
		else if (!strcmp(s, "signed")) add = SIGNED;
		else if (!strcmp(s, "unsigned")) add = UNSIGNED;
		else die(t, "'%s' isn't allowed here", s);
		if (!add) continue;
		c += add;
		switch (c) {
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
		default: die(t, "these don't make a type");
		}
	}
	if (!ty) die(at, at->kind == T_ID ? "'%s' isn't a type" : "type expected before '%s'", at->kind == T_EOF ? "end of file" : at->s);
	return q ? qual(ty, ty->q | q) : ty;
}

static int quals(void) {
	int q = 0;
	for (;; tok = tok->next) {
		if (is("const")) q |= Q_CONST;
		else if (is("volatile")) q |= Q_VOLATILE;
		else if (is("restrict")) q |= Q_RESTRICT;
		else if (!is("_Atomic")) return q;
	}
}

// What follows a declarator's name: (params) or [length]
static Type *suffix(Type *ty, Var **params) {
	Tok *t = tok;
	if (eat("(")) {
		Type *f = newtype(TY_FUNC, NULL);
		Var *list = NULL, **end = &list;
		enter();
		if (eat(")")) f->old = true;
		else if (is("void") && nextis(")")) tok = tok->next->next;
		else if (tok->kind == T_ID && !istype(tok)) {
			// the old way: only names, whose types come before the {
			f->old = true;
			do {
				if (tok->kind != T_ID) die(tok, "name expected");
				*end = newvar(tok->name, NULL, V_LOCAL);
				end = &(*end)->pnext;
				tok = tok->next;
			} while (eat(","));
			need(")");
		} else {
			do {
				if (eat("...")) { f->va = true; break; }
				Spec sp = {0};
				Name *n = NULL;
				Type *p = declarator(declspec(&sp), &n, NULL);
				if (isarr(p)) p = qual(ptrto(p->base), p->q);
				else if (p->kind == TY_FUNC) p = ptrto(p);
				if (p->kind == TY_VOID) die(tok, "a parameter can't be void");
				Var *v = newvar(n, p, V_LOCAL);
				if (n) {
					if (n->var && n->var->depth == depth) die(tok, "there are two parameters %s", n->s);
					bind(v);
				}
				*end = v;
				end = &v->pnext;
			} while (eat(","));
			need(")");
		}
		leave();
		f->params = list;
		if (params) *params = list;
		ty = suffix(ty, NULL);
		if (ty->kind == TY_FUNC || isarr(ty)) die(t, "a function can't return this");
		f->base = ty;
		return f;
	}
	if (eat("[")) {
		eat("static");
		int q = quals();
		eat("static");
		int n = -1;
		Node *len = NULL;
		if (is("*") && nextis("]")) { tok = tok->next; len = num(0, &tint, t); len->k = N_VAR; }
		else if (!is("]")) {
			len = rval(assignexpr());
			if (!isint(len->ty)) die(t, "an array's length must be a whole number");
			if (isk(len)) {
				if (len->v < 0 || len->v > 0x7fffffff) die(t, "bad array length");
				n = len->v;
				len = NULL;
			}
		}
		need("]");
		ty = suffix(ty, NULL);
		if (ty->kind != TY_VLA && !complete(ty)) die(t, "an array can't hold this");
		if (len || ty->kind == TY_VLA) {
			Type *a = newtype(TY_VLA, ty);
			a->vlen = len ? len->k == N_VAR && !len->var ? NULL : len : num(n, &tint, t);
			a->q = q;
			return a;
		}
		ty = arrayof(ty, n);
		ty->q = q; // a parameter's, for the pointer it becomes
	}
	return ty;
}

static Type *declarator(Type *ty, Name **nm, Var **params) {
	while (eat("*")) ty = qual(ptrto(ty), quals());
	if (is("(") && !istype(tok->next) && !(tok->next->kind == T_PUNCT && !strcmp(tok->next->s, ")"))) {
		// what's inside the () applies to what follows them, so skip it & come back
		Tok *in = tok = tok->next;
		for (int d = 1; d; tok = tok->next) {
			if (tok->kind == T_EOF) die(in, "no closing )");
			if (is("(")) d++;
			if (is(")")) d--;
		}
		// a function's own params are those nearest its name
		ty = suffix(ty, nm && in->kind == T_ID ? params : NULL);
		Tok *end = tok;
		tok = in;
		ty = declarator(ty, nm, params);
		need(")");
		tok = end;
		return ty;
	}
	if (tok->kind == T_ID && nm) {
		*nm = tok->name;
		tok = tok->next;
	}
	return suffix(ty, params);
}

static Type *typename(void) {
	Spec sp = {0};
	Tok *t = tok;
	Name *n = NULL;
	if (!istype(tok)) die(tok, "type expected before '%s'", tok->s);
	Type *ty = declarator(declspec(&sp), &n, NULL);
	if (n || sp.tdef || sp.stat || sp.ext) die(t, "only a type can be here");
	return ty;
}

static void staticassert(void) {
	Tok *t = tok;
	tok = tok->next;
	need("(");
	i64 v = constant();
	need(",");
	if (tok->kind != T_STR) die(tok, "string expected");
	char *s = tok->str;
	tok = tok->next;
	need(")");
	need(";");
	if (!v) die(t, "%s", s);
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

// Takes one designator, .name or [i], giving which of in's parts it is
static int designator(Init *in) {
	Tok *t = tok;
	if (is("[")) {
		if (in->ty->kind != TY_ARRAY) die(t, "this isn't an array");
		tok = tok->next;
		i64 i = constant();
		need("]");
		if (i < 0 || (in->ty->len >= 0 && i >= in->ty->len)) die(t, "past the end of the array");
		return i;
	}
	if (!isagg(in->ty)) die(t, "this isn't a struct or union");
	if (tok->next->kind != T_ID) die(tok, "member name expected");
	Mem *m = findmem(in->ty, tok->next->name);
	if (!m) die(tok, "there's no member %s", tok->next->s);
	int i = 0;
	for (Mem *p = in->ty->body->mem; p != m; p = p->next) i++;
	// for one in an anonymous struct, the same name is looked up again there
	if (m->name) tok = tok->next->next;
	return i;
}

// in's parts from i on. Without braces it takes only as many as there are. With more set, the part before i
// was just read
static void parts(Init *in, bool braces, int i, bool more) {
	int max = in->ty->kind == TY_UNION ? (i ? i : 1) : nkids(in->ty);
	for (;; more = true) {
		if (more) {
			if (braces) {
				if (eat("}")) return;
				need(",");
				if (eat("}")) return;
			} else {
				if (max >= 0 && i >= max) return;
				if (!is(",") || nextis("}") || nextis(".") || nextis("[")) return;
				tok = tok->next;
			}
		} else if (braces && eat("}")) return;
		if (braces && (is(".") || is("["))) {
			i = designator(in);
			Init *k = kid(in, i);
			if (is(".") || is("[")) {
				Init *path[64];
				int at[64], n = 0;
				while (is(".") || is("[")) {
					if (n == 64) die(tok, "too many designators");
					path[n] = k;
					at[n] = designator(k);
					k = kid(k, at[n++]);
				}
				need("=");
				init(k);
				while (n--) parts(path[n], false, at[n] + 1, true);
			} else {
				need("=");
				init(k);
			}
			i++;
			continue;
		}
		if (max >= 0 && i >= max) die(tok, "too many values");
		init(kid(in, i++));
	}
}

static void init(Init *in) {
	Type *ty = in->ty;
	Tok *t = tok;
	in->e = NULL;
	in->kid = NULL;
	in->n = in->cap = in->which = 0;
	if (ty->kind == TY_ARRAY) {
		bool br = is("{") && tok->next->kind == T_STR;
		Tok *s = br ? tok->next : tok;
		if (s->kind == T_STR && isint(ty->base) && size(ty->base) == size(s->ty->base) && (strchr(",;", s->next->s[0]) || !strcmp(s->next->s, "}"))) {
			tok = s->next;
			if (br) { eat(","); need("}"); }
			if (ty->len < 0) in->ty = ty = arrayof(ty->base, s->ty->len);
			if (s->ty->len - 1 > ty->len) die(s, "string is too long");
			in->e = varnode(strvar(s), s);
			return;
		}
	}
	if (ty->kind == TY_ARRAY || isagg(ty)) {
		if (isagg(ty)) size(ty);
		if (eat("{")) parts(in, true, 0, false);
		else {
			if (isagg(ty)) {
				// a whole struct, or else the value of its first member
				Node *n = assignexpr();
				if (isagg(n->ty) && n->ty->body == ty->body) { in->e = n; return; }
				tok = t;
			}
			if (nkids(ty)) parts(in, false, 0, false);
		}
		if (ty->kind == TY_ARRAY && ty->len < 0) in->ty = arrayof(ty->base, in->n);
		return;
	}
	if (eat("{")) {
		init(in);
		eat(",");
		need("}");
		return;
	}
	Node *e = assignexpr();
	in->e = convert(e, ty, t);
}

// Code that sets to from in. The rest of it is 0 already
static Node *initcode(Init *in, Node *to, Node *before, Tok *t) {
	if (in->e) {
		Node *n;
		if (in->ty->kind == TY_ARRAY) {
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
	return false;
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
		if (n->k != N_VAR || n->var->kind == V_LOCAL) return false;
		*v = n->var;
		*add = a;
		return true;
	}
	return false;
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
		if (n == 4) { float f = e->f; unsigned u; memcpy(&u, &f, 4); if (f != f) u = 0x7fc00000; v = u; }
		else { memcpy(&v, &e->f, 8); if (e->f != e->f) v = 0x7ff8000000000000ull; }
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

static Node *compound(Type *ty, Tok *t) {
	if (ty->kind == TY_VLA) die(t, "a compound literal can't have this type");
	Init *in = newinit(ty);
	init(in);
	ty = in->ty;
	Var *v;
	Node *n;
	if (depth == 0) {
		v = anon(ty);
		define(v, in, t);
		n = varnode(v, t);
	} else {
		v = newlocal(NULL, ty);
		n = comma(tovoid(initlocal(v, in, t)), varnode(v, t));
		n->v = 1;
	}
	return n;
}

// Statements

static Node *stmt(void);

static void addto(Node **cur, Node *n) {
	(*cur)->next = n;
	*cur = n;
}

static Node *exprstmt(Node *e, Tok *t) {
	Node *n = node(S_EXPR, NULL, t);
	n->a = e;
	n->sj = n->lab = sawsj;
	sawsj = false;
	return n;
}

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
	v->weak = sp->inl && !sp->stat && !sp->ext;
	bind(v);
	imported(v, sp);
	return v;
}

static Node *localdecl(void) {
	if (is("_Static_assert")) { staticassert(); return NULL; }
	Spec sp = {0};
	Type *base = declspec(&sp);
	Node head = {0}, *cur = &head;
	if (eat(";")) return NULL;
	do {
		Tok *t = tok;
		Name *n = NULL;
		Type *ty = declarator(base, &n, NULL);
		if (!n) die(t, "name expected");
		if (sp.tdef) {
			if (n->var && n->var->depth == depth && (n->var->kind != V_TYPEDEF || !same(n->var->ty, ty, false))) die(t, "%s is declared twice", n->s);
			bind(newvar(n, ty, V_TYPEDEF));
			Node *vs = vlasizes(ty);
			if (vs) addto(&cur, exprstmt(vs, t));
			continue;
		}
		if (ty->kind == TY_FUNC || sp.ext) { global(n, ty, &sp, t); continue; }
		if (n->var && n->var->depth == depth) die(t, "%s is declared twice", n->s);
		if (sp.stat) {
			Var *v = anon(ty);
			v->name = n;
			v->sym = fmt("%s.%d", n->s, nanon++);
			v->align = sp.align;
			bind(v);
			Init *in = NULL;
			if (eat("=")) {
				in = newinit(ty);
				init(in);
				v->ty = in->ty;
			}
			define(v, in, t);
			continue;
		}
		Node *vs = vlasizes(ty);
		if (vs) addto(&cur, exprstmt(vs, t));
		if (ty->kind == TY_VLA) {
			// a pointer to room on the stack. The name means what it points to
			Var *p = newlocal(NULL, ptrto(&tvoid));
			Node *al = node(N_ALLOCA, p->ty, t);
			al->a = cast(sizenode(ty, t), &tint);
			addto(&cur, exprstmt(assign(varnode(p, t), al, t), t));
			Var *v = newvar(n, ty, V_LOCAL);
			v->body = deref(cast(varnode(p, t), ptrto(ty)), t);
			bind(v);
			sawvla = true;
			if (is("=")) die(tok, "a variable length array can't have values");
			continue;
		}
		Var *v = newlocal(n, ty);
		v->align = sp.align;
		bind(v);
		if (eat("=")) {
			Init *in = newinit(ty);
			init(in);
			v->ty = in->ty;
			Node *c = initlocal(v, in, t);
			if (c) addto(&cur, exprstmt(c, t));
		}
		if (!complete(v->ty)) die(t, "%s has a type that isn't complete", n->s);
	} while (eat(","));
	need(";");
	if (!head.next) return NULL;
	if (head.next == cur) return cur;
	// they share the block's scope, so this is only a list
	Node *b = node(S_BLOCK, NULL, head.next->tok);
	b->a = head.next;
	for (Node *s = b->a; s; s = s->next) b->lab |= s->lab;
	return b;
}

static Node *block(void) {
	Node *b = node(S_BLOCK, NULL, tok), head = {0}, *cur = &head;
	while (!eat("}")) {
		Node *s;
		if (istype(tok) && !(tok->kind == T_ID && nextis(":"))) s = localdecl();
		else s = stmt();
		if (!s) continue;
		addto(&cur, s);
		b->lab |= s->lab;
	}
	b->a = head.next;
	return b;
}

static Node *condition(Node *s) {
	Node *c = scalar(expr());
	s->sj |= sawsj;
	s->lab |= sawsj;
	sawsj = false;
	return c;
}

static Node *body(Node *s) {
	enter();
	Node *b = stmt();
	leave();
	if (b) s->lab |= b->lab;
	return b;
}

static Node *loopbody(Node *s) {
	Node *l = curloop;
	bool il = inloop, sv = sawvla;
	curloop = s;
	inloop = true;
	sawvla = false;
	Node *b = body(s);
	s->vla = sawvla;
	curloop = l;
	inloop = il;
	sawvla |= sv;
	return b;
}

static Node *casebody(Node *n) {
	// a label at the end of a block is an error, but a common one
	if (is("}")) return NULL;
	n->a = istype(tok) && !(tok->kind == T_ID && nextis(":")) ? localdecl() : stmt();
	return n->a;
}

// Sets lab on what has one of a switch's cases inside, & tells if s does
static bool markcases(Node *s) {
	if (!s) return false;
	bool in = s->k == S_CASE;
	if (s->k == S_BLOCK) for (Node *x = s->a; x; x = x->next) in |= markcases(x);
	else if (s->k == S_CASE || s->k == S_LABEL) in |= markcases(s->a);
	else if (s->k == S_IF) { in |= markcases(s->b); in |= markcases(s->c); }
	else if (s->k == S_LOOP) in |= markcases(s->b);
	s->lab |= in;
	return in;
}

static Node *stmt(void) {
	Tok *t = tok;
	if (eat("{")) {
		enter();
		Node *b = block();
		leave();
		return b;
	}
	if (eat(";")) return NULL;
	if (eat("if")) {
		Node *n = node(S_IF, NULL, t);
		enter();
		need("(");
		n->a = condition(n);
		need(")");
		n->b = body(n);
		if (eat("else")) n->c = body(n);
		leave();
		return n;
	}
	if (eat("while")) {
		Node *n = node(S_LOOP, NULL, t);
		need("(");
		n->a = condition(n);
		need(")");
		n->b = loopbody(n);
		return n;
	}
	if (eat("do")) {
		Node *n = node(S_LOOP, NULL, t);
		n->post = true;
		n->b = loopbody(n);
		need("while");
		need("(");
		n->a = condition(n);
		need(")");
		need(";");
		return n;
	}
	if (eat("for")) {
		Node *n = node(S_LOOP, NULL, t), *first = NULL;
		enter();
		need("(");
		if (istype(tok)) first = localdecl();
		else if (!eat(";")) { first = exprstmt(rval(expr()), t); need(";"); }
		if (!is(";")) n->a = condition(n);
		need(";");
		if (!is(")")) {
			n->c = rval(expr());
			if (sawsj) die(t, "setjmp can't be here");
		}
		need(")");
		n->b = loopbody(n);
		leave();
		if (!first) return n;
		Node *b = node(S_BLOCK, NULL, t);
		b->a = first;
		first->next = n;
		b->lab = n->lab | first->lab;
		return b;
	}
	if (eat("switch")) {
		Node *n = node(S_SWITCH, NULL, t);
		need("(");
		n->a = condition(n);
		if (!isint(n->a->ty)) die(t, "switch needs a whole number");
		n->a = cast(n->a, promote(n->a->ty));
		need(")");
		Node *s = curswitch;
		bool is1 = inswitch;
		curswitch = n;
		inswitch = true;
		Node **end = &n->cases;
		n->b = body(n);
		curswitch = s;
		inswitch = is1;
		// they were put in front, so turn them round
		Node *r = NULL;
		for (Node *c = *end, *x; c; c = x) { x = c->cnext; c->cnext = r; r = c; }
		n->cases = r;
		// plain when all cases are right in its block
		int ncase = 0, direct = 0;
		for (Node *c = r; c; c = c->cnext) ncase++;
		Node *b = n->b;
		for (b = b && b->k == S_BLOCK ? b->a : b; b; b = n->b->k == S_BLOCK ? b->next : NULL)
			for (Node *c = b; c && c->k == S_CASE; c = c->a) direct++;
		if (ncase != direct) {
			n->lab = true;
			markcases(n->b);
		}
		return n;
	}
	if (is("case") || is("default")) {
		Node *n = node(S_CASE, NULL, t);
		if (!curswitch) die(t, "'%s' isn't in a switch", t->s);
		n->op = is("default");
		tok = tok->next;
		if (!n->op) n->v = fit(curswitch->a->ty, constant());
		need(":");
		for (Node *c = curswitch->cases; c; c = c->cnext)
			if (c->op == n->op && c->v == n->v) die(t, "there are two of this case");
		n->cnext = curswitch->cases;
		curswitch->cases = n;
		casebody(n);
		n->lab = n->a && n->a->lab;
		return n;
	}
	if (eat("break")) {
		need(";");
		if (!inloop && !inswitch) die(t, "break isn't in a loop or switch");
		return node(S_BREAK, NULL, t);
	}
	if (eat("continue")) {
		need(";");
		if (!inloop) die(t, "continue isn't in a loop");
		curloop->cont = true;
		return node(S_CONTINUE, NULL, t);
	}
	if (eat("goto")) {
		Node *n = node(S_GOTO, NULL, t);
		if (tok->kind != T_ID) die(tok, "label expected");
		n->tok = tok;
		tok = tok->next;
		need(";");
		n->cnext = gotos;
		gotos = n;
		return n;
	}
	if (eat("return")) {
		Node *n = node(S_RETURN, NULL, t);
		Type *r = curfn->ty->base;
		if (!is(";")) {
			Node *e = expr();
			if (r->kind == TY_VOID) {
				if (e->ty->kind != TY_VOID) die(t, "a void function can't return a value");
				n->b = e;
			} else n->a = convert(e, r, t);
			n->sj = n->lab = sawsj;
			sawsj = false;
		} else if (r->kind != TY_VOID) warn(t, "return has no value");
		need(";");
		return n;
	}
	if (tok->kind == T_ID && nextis(":")) {
		Node *n = node(S_LABEL, NULL, t);
		tok = tok->next->next;
		n->lab = true;
		for (Node *l = labels; l; l = l->cnext)
			if (l->tok->name == t->name) die(t, "there are two labels %s", t->s);
		n->cnext = labels;
		labels = n;
		casebody(n);
		return n;
	}
	Node *n = exprstmt(rval(expr()), t);
	need(";");
	return n;
}

static void function(Var *f, Var *params, Tok *t) {
	if (f->defined) die(t, "%s is defined twice", f->name->s);
	f->defined = true;
	curfn = f;
	locals = NULL;
	labels = gotos = NULL;
	sawvla = false;
	enter();
	Type *ty = f->ty;
	if (ty->old)
		for (Var *p = params; p; p = p->pnext) p->ty = NULL;
	while (!is("{")) {
		// the types of old style parameters
		Spec sp = {0};
		Type *base = declspec(&sp);
		do {
			Name *n = NULL;
			Type *pt = declarator(base, &n, NULL);
			if (isarr(pt)) pt = ptrto(pt->base);
			Var *p = params;
			while (p && p->name != n) p = p->pnext;
			if (!p || !ty->old) die(tok, "this isn't a parameter");
			p->ty = pt;
		} while (eat(","));
		need(";");
	}
	for (Var *p = params; p; p = p->pnext) {
		if (!p->name) die(t, "a parameter has no name");
		if (!p->ty) p->ty = &tint;
		if (!complete(p->ty)) die(t, "%s has a type that isn't complete", p->name->s);
		bind(p);
	}
	if (ty->base->kind != TY_VOID) size(ty->base);
	// __func__
	Name *fnm = name("__func__");
	Tok ft = { .kind = T_STR, .str = f->name->s, .ty = arrayof(&tchar, f->name->len + 1) };
	Node *pre = NULL;
	for (Var *p = params; p; p = p->pnext) {
		Node *vs = vlasizes(p->ty);
		if (vs) {
			vs = exprstmt(vs, t);
			vs->next = pre;
			pre = vs;
		}
	}
	need("{");
	for (Tok *p = tok; p && p->kind != T_EOF && !(p->bol && p->s[0] == '}'); p = p->next)
		if (p->name == fnm && p->kind == T_ID) {
			Var *v = strvar(&ft);
			Var *n = newvar(fnm, qual(v->ty, Q_CONST), V_GLOBAL);
			n->symb = v->symb;
			n->sym = v->sym;
			n->stat = n->defined = true;
			bind(n);
			break;
		}
	Node *b = block();
	if (pre) {
		Node *l = pre;
		while (l->next) l = l->next;
		l->next = b->a;
		b->a = pre;
	}
	leave();
	for (Node *g = gotos; g; g = g->cnext) {
		for (g->a = labels; g->a && g->a->tok->name != g->tok->name; g->a = g->a->cnext) ;
		if (!g->a) die(g->tok, "there's no label %s", g->tok->s);
	}
	f->body = b;
	Var *was = ty->params;
	ty->params = params;
	genfunc(f, locals, labels);
	ty->params = was;
	curfn = NULL;
}

static void external(void) {
	if (is("_Static_assert")) { staticassert(); return; }
	if (eat(";")) return;
	Spec sp = {0};
	Type *base = declspec(&sp);
	if (eat(";")) return;
	do {
		Tok *t = tok;
		Name *n = NULL;
		Var *params = NULL;
		Type *ty = declarator(base, &n, &params);
		if (!n) die(t, "name expected");
		if (sp.tdef) {
			Var *o = n->var;
			if (o && (o->kind != V_TYPEDEF || !same(o->ty, ty, false))) die(t, "%s is declared twice", n->s);
			if (!o) bind(newvar(n, ty, V_TYPEDEF));
			continue;
		}
		if (ty->kind == TY_VLA) die(t, "an array here needs a constant length");
		if (ty->kind == TY_VOID) die(t, "%s can't be void", n->s);
		Var *v = global(n, ty, &sp, t);
		if (sp.align > v->align) v->align = sp.align;
		if (ty->kind == TY_FUNC) {
			if (is("{") || (ty->old && istype(tok))) {
				Type *was = v->ty;
				v->ty = ty;
				function(v, params, t);
				// a prototype before it has more to check calls with
				if (!was->old) v->ty = was;
				return;
			}
			continue;
		}
		if (eat("=")) {
			if (v->defined) die(t, "%s is defined twice", n->s);
			Init *in = newinit(v->ty);
			init(in);
			v->ty = in->ty;
			define(v, in, t);
		} else if (!sp.ext && !v->defined && !v->body) {
			// defined at the end of the file, if nothing else does
			v->body = node(S_EXPR, NULL, t);
			v->lnext = tentative;
			tentative = v;
		}
	} while (eat(","));
	need(";");
}

void parse(Tok *t, Unit *u) {
	unit = u;
	tok = t;
	depth = 0;
	while (tok->kind != T_EOF) external();
	for (Var *v = tentative; v; v = v->lnext) {
		if (v->defined) continue;
		if (v->ty->kind == TY_ARRAY && v->ty->len < 0) v->ty = arrayof(v->ty->base, 1);
		tok = v->body->tok;
		define(v, NULL, tok);
	}
	// the next file starts clean
	for (; scope; scope = scope->snext) scope->name->var = NULL;
	for (; tags; tags = tags->next) tags->name->tag = NULL;
	tentative = strings = NULL;
}
