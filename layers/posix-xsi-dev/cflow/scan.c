// The scanner of cflow & cxref: enough of C to know what each name stands for where it's used
#include "scan.h"
#include <stdarg.h>
#include <sys/wait.h>

_Noreturn void fail(const char *a, const char *b) {
	fflush(stdout);
	fprintf(stderr, "%s: %s%s%s\n", tool, a, b ? ": " : "", b ? b : "");
	exit(1);
}
void *grow(void *p, size_t n) {
	if (!(p = realloc(p, n))) fail("out of memory", NULL);
	return p;
}
// Text like printf's, in new memory
char *fmt(const char *f, ...) {
	va_list a;
	va_start(a, f);
	int n = vsnprintf(NULL, 0, f, a);
	va_end(a);
	char *s = grow(NULL, n + 1);
	va_start(a, f);
	vsnprintf(s, n + 1, f, a);
	va_end(a);
	return s;
}
// s in ' ', for sh
char *quote(const char *s) {
	char *r = grow(NULL, strlen(s) * 4 + 3), *o = r;
	*o++ = '\'';
	for (; *s; s++) {
		if (*s == '\'') { strcpy(o, "'\\''"); o += 4; }
		else *o++ = *s;
	}
	strcpy(o, "'");
	return r;
}
bool ends(const char *s, const char *end) {
	size_t n = strlen(s), m = strlen(end);
	return n > m && !strcmp(s + n - m, end);
}

// Tokens. The text of each is kept once, so two are the same when their pointers are

typedef struct { char *s, *file; int line; } Tok;
static Tok *toks, *t;
static int ntok, captok;

typedef struct Text { struct Text *next; char s[]; } Text;
static Text *texts[4096];
static char *keep(const char *s, int n) {
	unsigned h = 5381;
	for (int i = 0; i < n; i++) h = h * 33 + (unsigned char)s[i];
	Text **b = &texts[h & 4095];
	for (Text *p = *b; p; p = p->next) if (!strncmp(p->s, s, n) && !p->s[n]) return p->s;
	Text *p = grow(NULL, sizeof *p + n + 1);
	memcpy(p->s, s, n);
	p->s[n] = 0;
	p->next = *b;
	*b = p;
	return p->s;
}

static bool start(int c) { return isalpha(c) || c == '_' || c >= 128; }
static bool isid(Tok *k) { return start((unsigned char)k->s[0]) && !ends(k->s, "\"") && !ends(k->s, "'"); }
static bool at(const char *s) { return !strcmp(t->s, s); }
static bool oneof(char *s, const char *const *l) {
	for (; *l; l++) if (!strcmp(s, *l)) return true;
	return false;
}

static void split(char *p, char *file) {
	int line = 1;
	ntok = 0;
	bool bol = true;
	while (true) {
		char *s = p;
		if (*p == '\n') { line++; p++; bol = true; continue; }
		if (*p && isspace((unsigned char)*p)) { p++; continue; }
		if (*p == '#' && bol) {
			// #line 1 "file", or as others write it, # 1 "file" 2
			p++;
			while (*p == ' ') p++;
			if (!strncmp(p, "line", 4)) p += 4;
			char *e;
			int n = strtol(p, &e, 10);
			if (e != p) {
				line = n - 1;
				while (*e == ' ') e++;
				if (*e == '"') { p = ++e; e += strcspn(e, "\"\n"); file = keep(p, e - p); }
			}
			p = e + strcspn(e, "\n");
			continue;
		}
		bol = false;
		if (ntok == captok) toks = grow(toks, (captok = captok ? captok * 2 : 4096) * sizeof *toks);
		if (!*p) { toks[ntok++] = (Tok){ "", file, line }; return; }
		while (start((unsigned char)*p) || (p > s && isdigit((unsigned char)*p))) p++;
		if (p == s && (isdigit((unsigned char)*p) || (*p == '.' && isdigit((unsigned char)p[1])))) {
			for (p++; start((unsigned char)*p) || isdigit((unsigned char)*p) || *p == '.' || ((*p == '+' || *p == '-') && strchr("eEpP", p[-1])); ) p++;
		} else if (*p == '"' || *p == '\'') {
			char q = *p++;
			while (*p && *p != q && *p != '\n') p += *p == '\\' && p[1] ? 2 : 1;
			if (*p == q) p++;
		} else if (p == s) {
			if (!strncmp(p, "...", 3)) p += 3;
			else if (!strncmp(p, "->", 2)) p += 2;
			else p++;
		}
		toks[ntok++] = (Tok){ keep(s, p - s), file, line };
	}
}

// Scopes: a list of names for each { we're in

static Decl *scope[256];
static int depth;
static char *in;

static void push(void) {
	if (depth == 255) fail(t->file, "too many { in each other");
	scope[++depth] = NULL;
}
static void pop(void) { scope[depth--] = NULL; }
static Decl *look(char *s) {
	for (int i = depth; i >= 0; i--)
		for (Decl *d = scope[i]; d; d = d->next) if (d->name == s) return d;
	return NULL;
}
static bool istype(char *s) { Decl *d = look(s); return d && d->kind == TYPE; }

static void add(Tok *k, char *type, Kind kind, Store store, bool body) {
	Decl *d = grow(NULL, sizeof *d);
	*d = (Decl){ scope[depth], k->s, type, kind, store, k->file, in, k->line, body };
	scope[depth] = d;
	declared(d);
}
static void use(void) {
	used(look(t->s), t->s, t->file, t->line, in, !strcmp(t[1].s, "("));
	t++;
}

static const char *const stores[] = { "typedef", "extern", "static", "auto", "register", "_Thread_local", "inline", "_Noreturn", "__inline", "__extension__", NULL };
static const char *const quals[] = { "const", "volatile", "restrict", "_Atomic", "__restrict", "__const", "__volatile__", NULL };
static const char *const types[] = { "void", "char", "short", "int", "long", "float", "double", "signed", "unsigned", "_Bool", "_Complex",
	"struct", "union", "enum", "__builtin_va_list", "_Alignas", "__signed__", NULL };
static const char *const others[] = { "if", "else", "while", "do", "for", "switch", "case", "default", "return", "goto", "break", "continue",
	"sizeof", "_Alignof", "_Generic", "_Static_assert", "__attribute__", "__asm__", "asm", NULL };

static bool keyword(char *s) { return oneof(s, stores) || oneof(s, quals) || oneof(s, types) || oneof(s, others); }
// whether a type starts here
static bool typehere(void) {
	return isid(t) && (oneof(t->s, stores) || oneof(t->s, quals) || oneof(t->s, types) || (istype(t->s) && strcmp(t[1].s, ":")));
}

static void expr(const char *until);
static void declaration(bool params, bool member);
static char *declarator(char *base, Tok **name, bool *fn, Tok **params);

// From a ( [ or { to the one that closes it, taking the names in it
static void group(void) {
	char *close = at("(") ? ")" : at("[") ? "]" : "}";
	t++;
	while (*t->s && !at(close)) { expr(close); if (at(",") || at(";") || (*t->s && !at(close) && strchr(")]}", *t->s))) t++; }
	if (*t->s) t++;
}
// Past a ( with all in it
static void skipgroup(void) {
	int n = 0;
	do {
		if (at("(")) n++;
		if (at(")")) n--;
		t++;
	} while (n && *t->s);
}

// Takes the names up to one of the characters in until, a , or a ; outside brackets
static void expr(const char *until) {
	while (*t->s && !at(",") && !at(";") && !(strchr(until, *t->s) && !t->s[1])) {
		if (at(".") || at("->")) { t++; if (isid(t)) t++; }
		else if (at("__attribute__") || at("asm") || at("__asm__")) { t++; if (at("(")) skipgroup(); }
		else if (at("(")) {
			t++;
			if (typehere()) { declaration(true, true); if (at(")")) t++; }
			else {
				while (*t->s && !at(")")) { expr(")"); if (at(",") || at(";") || at("]") || at("}")) t++; }
				if (*t->s) t++;
			}
		} else if (at("[") || at("{")) group();
		else if (strchr(")]}", *t->s)) return;
		else if (isid(t) && !keyword(t->s)) use();
		else if (typehere()) {
			// a type in _Generic
			declaration(true, true);
		} else t++;
	}
}

static char *join(char *a, char *b) {
	if (!*a) return b;
	bool space = (isalnum((unsigned char)a[strlen(a) - 1]) || a[strlen(a) - 1] == '_') && *b != '(' && *b != '[';
	return fmt("%s%s%s", a, space ? " " : "", b);
}

// The body of a struct or union
static void members(void) {
	t++;
	while (*t->s && !at("}")) { Tok *was = t; declaration(false, true); if (at(";") || t == was) t++; }
	if (*t->s) t++;
}

// The types before a declarator. Gives what they are, without extern & the like
static char *specs(char **store) {
	char *r = "";
	bool any = false;
	*store = "";
	while (isid(t)) {
		if (at("_Alignas") || at("__attribute__")) { t++; if (at("(")) group(); }
		else if (oneof(t->s, stores)) {
			if (at("typedef") || at("extern") || at("static")) *store = t->s;
			t++;
		} else if (oneof(t->s, quals)) {
			r = join(r, t->s);
			t++;
			if (at("(")) { group(); any = true; }
		} else if (at("struct") || at("union") || at("enum")) {
			bool en = at("enum");
			r = join(r, t->s);
			any = true;
			t++;
			if (isid(t)) { r = join(r, t->s); t++; }
			if (at("{")) {
				if (!en) members();
				else {
					t++;
					while (*t->s && !at("}")) {
						Tok *k = t++;
						if (at("=")) { t++; expr("}"); }
						if (isid(k)) add(k, "int", CONST, depth ? AUTO : STATIC, false);
						if (at(",")) t++;
					}
					if (*t->s) t++;
				}
			}
		} else if (oneof(t->s, types)) { r = join(r, t->s); any = true; t++; }
		else if (!any && istype(t->s)) { r = join(r, t->s); any = true; use(); }
		else break;
	}
	return any ? r : join(r, "int");
}

// A declarator, whose name goes to name if it has one. Gives the type with the name left out, as in char *(*)().
// fn is whether it's a function, & then params is where its ( is
static char *declarator(char *base, Tok **name, bool *fn, Tok **params) {
	char *stars = "";
	while (at("*") || oneof(t->s, quals)) { stars = at("*") ? fmt("%s*", stars) : join(stars, t->s); t++; }
	char *inner = "";
	bool nested = false, infn = false;
	if (at("(") && !(t++, typehere() || at(")"))) {
		// (*name) or (name)
		inner = declarator("", name, &infn, params);
		if (at(")")) t++;
		nested = true;
	} else if (t[-1].s[0] == '(' && !t[-1].s[1] && (typehere() || at(")"))) t--;
	else if (isid(t) && !keyword(t->s)) { *name = t; t++; }
	char *post = "";
	bool first = true;
	while (at("(") || at("[")) {
		if (at("(")) {
			if (first && (!nested || !*inner)) { *fn = true; *params = t; }
			post = fmt("%s()", post);
			skipgroup();
		} else {
			char *s = "[";
			for (Tok *k = t + 1; *k->s && strcmp(k->s, "]"); k++) s = fmt("%s%s", s, k->s);
			post = fmt("%s%s]", post, s);
			group();
		}
		first = false;
	}
	if (infn) *fn = true;
	while (at("__attribute__") || at("asm") || at("__asm__")) { t++; if (at("(")) skipgroup(); }
	if (*base && *stars) base = fmt("%s %s", base, stars);
	else base = fmt("%s%s", base, stars);
	return *inner ? fmt("%s(%s)%s", base, inner, post) : fmt("%s%s", base, post);
}

// The parameters from the ( at k. t stays where it is
static void parameters(Tok *k) {
	Tok *was = t;
	t = k + 1;
	while (*t->s && !at(")")) {
		if (typehere()) declaration(true, false);
		else if (isid(t) && !keyword(t->s)) {
			// the old way, f(a, b) int a, b; {. Those not declared after it are ints
			Tok *id = t++;
			bool later = false;
			for (Tok *p = was; *p->s && strcmp(p->s, "{"); p++) if (p->s == id->s) later = true;
			if (!later) add(id, "int", DATA, AUTO, false);
		} else t++;
		if (at(",")) t++;
	}
	t = was;
}

static void statement(void);
static void block(void) {
	t++;
	while (*t->s && !at("}")) statement();
}

// From specifiers to a ; which is left. params: one parameter, a cast or the like, up to a , or ).
// member: its names are a struct's, or there are none
static void declaration(bool params, bool member) {
	char *store, *base;
	base = specs(&store);
	while (*t->s && !at(";") && !at(")")) {
		Tok *name = NULL, *par = NULL, *was = t;
		bool fn = false;
		char *type = declarator(base, &name, &fn, &par);
		// a function given as a parameter is a pointer to it
		if (params) fn = false;
		bool body = fn && !depth && !params && !member && (at("{") || typehere());
		if (name && !member) {
			bool ext = !strcmp(store, "extern");
			Kind kind = !strcmp(store, "typedef") ? TYPE : fn ? FUNC : DATA;
			Store st = kind == TYPE ? depth ? AUTO : STATIC : !strcmp(store, "static") ? STATIC
				: (fn && !body) || (ext && !at("=")) ? EXTERN : depth ? AUTO : GLOBAL;
			// a function that's static stays so in later declarations
			Decl *d = fn && !depth ? look(name->s) : NULL;
			if (d && d->store == STATIC) st = STATIC;
			add(name, type, kind, st, body);
		}
		if (body) {
			in = name ? name->s : NULL;
			push();
			parameters(par);
			while (*t->s && !at("{")) { was = t; declaration(false, false); if (at(";") || t == was) t++; }
			block();
			if (in) funcend(in, t->file, t->line);
			pop();
			in = NULL;
			return;
		}
		if (at(":")) { t++; expr(";"); }
		if (at("=")) { t++; expr(";"); }
		if (params) return;
		if (at(",")) t++;
		else if (t == was) t++;
	}
}

static void statement(void) {
	if (at("{")) { push(); block(); pop(); if (*t->s) t++; }
	else if (at("if") || at("while") || at("switch")) {
		bool cond = at("if");
		t++;
		if (at("(")) group();
		statement();
		if (cond && at("else")) { t++; statement(); }
	} else if (at("for")) {
		push();
		t++;
		if (at("(")) t++;
		if (typehere()) declaration(false, false); else while (*t->s && !at(";")) { expr(";"); if (at(",")) t++; }
		if (at(";")) t++;
		while (*t->s && !at(")")) { expr(")"); if (at(",") || at(";") || at("]") || at("}")) t++; }
		if (*t->s) t++;
		statement();
		pop();
	} else if (at("do")) { t++; statement(); if (at("while")) { t++; if (at("(")) group(); } if (at(";")) t++; }
	else if (at("case")) { t++; expr(":"); if (at(":")) t++; }
	else if (at("goto")) { t++; if (*t->s) t++; if (at(";")) t++; }
	else if (isid(t) && !strcmp(t[1].s, ":")) t += 2;
	else if (at("_Static_assert")) { t++; if (at("(")) group(); if (at(";")) t++; }
	else if (typehere()) { declaration(false, false); if (*t->s && !at("}")) t++; }
	else {
		Tok *was = t;
		while (*t->s && !at(";") && !at("}")) { expr(";"); if (at(",") || at(")") || at("]")) t++; }
		if (at(";") || (t == was && *t->s && !at("}"))) t++;
	}
}

void scan(FILE *f, char *file) {
	size_t n = 0, cap = 65536, r;
	char *b = grow(NULL, cap);
	while ((r = fread(b + n, 1, cap - n - 1, f))) {
		n += r;
		if (cap - n < 2) b = grow(b, cap *= 2);
	}
	b[n] = 0;
	split(b, file);
	free(b);
	t = toks;
	depth = 0;
	scope[0] = NULL;
	in = NULL;
	while (*t->s) {
		Tok *was = t;
		if (at("_Static_assert")) { t++; if (at("(")) group(); }
		else declaration(false, false);
		if (at(";") || at("}") || t == was) if (*t->s) t++;
	}
}

// Whether what popen ran went well
bool ended(FILE *f) { return pclose(f) == 0; }

void preprocess(char *opts, char *path) {
	fflush(stdout);
	FILE *f = popen(fmt("c17 -E %s -- %s", opts, quote(path)), "r");
	if (!f) fail("c17", "can't run it");
	scan(f, path);
	if (!ended(f)) exit(1);
}
