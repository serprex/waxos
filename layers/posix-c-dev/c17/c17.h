// c17: a C17 compiler & linker for waxos. Each source file goes through
//   c.l      tokens
//   pp.c     the preprocessor
//   c.y      a tree for each function, with constants folded
//   asm.c    the code of __asm__
//   gen.c    wasm code for each tree, with the names it uses left to fill in
//   link.c   writes objects
//   link.wa  joins them into a program. ../ld/link.wa has the code
// Types: char is signed, int & long & pointers have 32 bits, long double is double.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>

typedef long long i64;
typedef unsigned long long u64;

typedef struct { unsigned char *p; int n, cap; } Buf;

typedef struct Name Name;
typedef struct Tok Tok;
typedef struct Type Type;
typedef struct Node Node;
typedef struct Var Var;
typedef struct Mem Mem;
typedef struct Macro Macro;
typedef struct Symb Symb;
typedef struct Spec Spec;

// A word of the source. Each text has one Name, so they're compared by address
struct Name {
	char *s;
	int len;
	Name *next;
	int op, v;   // of a word the parser knows
	Macro *macro;
	Name *guard; // of a file's path: the X, if it's all in #ifndef X
	Var *var;    // what it means in the innermost scope
	Type *tag;
};

enum { T_ID, T_PUNCT, T_STR, T_CHAR, T_PPNUM, T_NUM, T_EOF };

typedef struct Hide { struct Hide *next; Name *name; } Hide;

struct Tok {
	int kind;
	Tok *next;
	char *s;     // its text
	int op;      // its token in the parser, for a T_PUNCT or a word it knows
	Name *name;  // of a T_ID
	char *file;
	int line;
	bool bol, space; // starts a line, has space before it
	Hide *hide;  // macros it isn't expanded by
	Type *ty;    // of a number or string
	i64 v;       // of a number, or which of those with the same op it is
	double f;
	char *str;   // a string's bytes, with the 0 at its end
};

enum {
	TY_VOID, TY_BOOL, TY_CHAR, TY_SHORT, TY_INT, TY_LONG, TY_LLONG, TY_FLOAT, TY_DOUBLE, TY_LDOUBLE,
	TY_PTR, TY_FUNC, TY_ARRAY, TY_VLA, TY_STRUCT, TY_UNION
};
enum { Q_CONST = 1, Q_VOLATILE = 2, Q_RESTRICT = 4, Q_ATOMIC = 8 };

enum { MAXLEAF = 2 };

// What a struct or union has, shared by all copies of its type
typedef struct {
	Name *name;
	Mem *mem, **end;
	int size, align;
	i64 bits;    // where the next member may start
	bool done, flex;
	Type *cx;    // of a complex number: the type of its two parts. Else NULL
	// a small struct or union is passed & kept as the numbers & pointers in it: how many, or 0 when it isn't one, & where each is
	int nleaf;
	Type *leaf[MAXLEAF];
	int leafat[MAXLEAF];
	// it's a union of more than one, or has one in it. It's passed as its leaves, but kept in memory
	bool mixed;
} Body;

struct Type {
	int kind;
	bool uns;
	bool plain;  // char without signed or unsigned
	int q;
	Type *base;  // of a pointer or array, or what a function returns
	int len;     // of an array, -1 when not known yet
	Node *vlen;  // of a variable length array
	Var *vsize;  // a local with its size in bytes
	Var *params; // by pnext
	bool va, old; // has "...", has no prototype
	Body *body;
	int depth;   // a tag's scope
};

struct Mem {
	Mem *next;
	Name *name;  // NULL for an anonymous struct or a bit-field with no name
	Type *ty;
	int off, align;
	bool bit;
	int bitoff, width;
};

enum { V_LOCAL, V_GLOBAL, V_FUNC, V_TYPEDEF, V_ENUM };

struct Var {
	Name *name;
	Tok *tok;    // where it's declared
	char *sym;   // its name for the linker
	Type *ty;
	int kind;
	i64 v;       // of an enum constant
	int depth;   // its scope
	Var *outer;  // what the name meant before
	Var *snext, *pnext, *lnext; // next in the scope, the params, the locals
	bool inner;  // a local of a { } in the function, in its vars by bnext
	Var *bnext;
	bool stat, addr, weak, defined, tls;
	int align;
	// locals: their wasm local, one for each leaf of a small struct, or with inmem their place in the frame.
	// byref: the local has its address
	bool inmem, byref;
	int idx[MAXLEAF], off;
	// the linker's side
	Symb *symb;
	Node *body;
};

enum {
	N_NUM, N_VAR, N_MEMBER, N_DEREF, N_ADDR, N_CAST,
	N_ADD, N_SUB, N_MUL, N_DIV, N_MOD, N_AND, N_OR, N_XOR, N_SHL, N_SHR,
	N_EQ, N_NE, N_LT, N_LE, N_GT, N_GE, // keep these 16 in this order
	N_NEG, N_BITNOT, N_NOT, N_LAND, N_LOR, N_COND, N_COMMA,
	N_ASSIGN, N_OPASSIGN, N_CAS, N_CALL, N_ASM, N_VAPTR, N_ALLOCA, N_SETJMP,
	N_CX,        // a complex number, with parts a & b
	N_REPEAT,    // does a until that's true
	N_ZERO, N_COPY, // fill a with zeros, copy b's bytes to a: v bytes
	S_EXPR, S_BLOCK, S_IF, S_LOOP, S_SWITCH, S_CASE, S_LABEL, S_GOTO, S_BREAK, S_CONTINUE, S_RETURN
};

struct Node {
	int k;
	Type *ty;
	Tok *tok;
	Node *next;
	Node *a, *b, *c, *d;
	i64 v;
	double f;
	Var *var;
	Mem *mem;
	Buf *code;   // of N_ASM
	Type *opty;  // N_OPASSIGN: what it's computed as
	int op;      // N_OPASSIGN: N_ADD & so on, or N_ASSIGN to swap b with what's there
	bool post;   // N_OPASSIGN: gives the old value. S_LOOP: do while
	// statements
	bool lab;    // is made of pieces, see gen.c
	bool sj;     // its expression calls setjmp
	bool cont, vla; // a loop with continue, or a variable length array
	Node *cases; // of a switch, by cnext
	Node *cnext;
	Var *vars;   // S_BLOCK: its own locals, by bnext
	// S_LABEL: how many gotos it has, & for gen.c those seen so far & where the first is.
	// blk: it's the end of a block, for the gotos above it. loop: it starts one, for those below, that ends with its { }.
	// at: that block's or loop's depth, else its piece. S_CASE has at & seq too
	int uses, seen, first, at;
	int seq, cuts; // its place among labels & cases, & how many pieces start before it
	bool blk, loop, noloop;
	Node *in, *after, *onext; // labels whose blocks open at the start of this, or after it, by onext
	Node *loops, *lnext;      // S_BLOCK: labels in it that start a loop
};

// The output: what .o files hold
enum { R_CALL, R_TYPE, R_FUNCPTR, R_ADDR, R_FUNCPTR32, R_ADDR32 };
// something to fill in at off. In code nothing is there yet: a call & a type lack their number, & an address all of it.
// In data 4 bytes are
typedef struct { int off, kind, add; char *sig; Symb *to; } Rel;
typedef struct Imp Imp;

enum { S_UNDEF, S_FUNC, S_DATA, S_IMPORT };
struct Symb {
	char *name;
	int kind;
	bool local, weak, tls;
	char *sig;   // of a function: its params > its results, of i l f d, or v for none
	Type *ty;    // of a function from elsewhere: what gives sig once all structs are known
	char *mod, *field; // of an import
	Buf code;    // code with its locals, or data. Data past the end of this is 0
	Rel *rel;
	int nrel, crel;
	int size, align;
	// in the object: its number among functions, the global with its address, & where its data is
	int idx, glob, addr;
	Imp *imps;
};
typedef struct { Symb **s; int n, cap; } Unit;

// main.c
void *mk(size_t n);
char *fmt(const char *f, ...);
void put1(Buf *b, int c);
void putn(Buf *b, const void *p, int n);
void uleb(Buf *b, u64 v);
void sleb(Buf *b, i64 v);
_Noreturn void die(Tok *t, const char *f, ...);
_Noreturn void fail(const char *f, ...);
void warn(Tok *t, const char *f, ...);
char *readall(const char *path, int *len);
extern char **incdirs;
extern int nincdirs;

// c.l
Tok *tokenize(char *p, char *file);

// pp.c
Name *intern(const char *s, int n);
Name *name(const char *s);
void ppinit(void);
void cmdmacro(char *def);
Tok *preprocess(char *path);
void printtoks(Tok *t, FILE *f);
void lexed(Tok *t);

// c.y
extern Type tvoid, tbool, tchar, tschar, tuchar, tshort, tushort, tint, tuint, tlong, tulong, tllong, tullong, tfloat, tdouble, tldouble;
Type *arrayof(Type *t, int n);
int size(Type *t);
bool isint(Type *t);
bool isflo(Type *t);
bool isagg(Type *t);
bool isscalar(Type *t);
void parse(Tok *t, Unit *u);

// asm.c
void assemble(Tok *t, const char *s, const char *args, int want, Buf *b);

// gen.c
extern Unit *unit;
char wt(Type *t);
char *sigof(Type *fn, Node *args);
Symb *newsym(Var *v, int kind);
void addrel(Symb *s, int off, int kind, Symb *to, char *sig, int add);
void genfunc(Var *f, Var *locals, Node *labels);

// link.c
Buf object(Unit *u);
void writefile(const char *path, const void *p, int n);

// link.wa
void linkneed(const char *name);                         // a name the program needs
void linkadd(const char *path, const void *p, int len);  // a .o, or the parts of a .a that define what's missing
void *linkall(int strip, int *len);                      // the program
