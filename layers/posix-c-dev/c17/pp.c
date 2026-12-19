// Tokens & the preprocessor
#include "c17.h"
#include <ctype.h>
#include <time.h>

struct Macro {
	bool fn, va;
	Name **par;
	int np;
	Tok *body;
	int special; // 1 __FILE__, 2 __LINE__
};

static Name **names;
static int nnames, cnames;

Name *intern(const char *s, int n) {
	if (nnames * 2 >= cnames) {
		int c = cnames ? cnames * 2 : 4096;
		Name **t = calloc(c, sizeof *t);
		if (!t) fail("out of memory");
		for (int i = 0; i < cnames; i++)
			for (Name *p = names[i], *q; p; p = q) {
				q = p->next;
				unsigned h = 5381;
				for (int j = 0; j < p->len; j++) h = h * 33 + (unsigned char)p->s[j];
				p->next = t[h & (c - 1)];
				t[h & (c - 1)] = p;
			}
		free(names);
		names = t;
		cnames = c;
	}
	unsigned h = 5381;
	for (int i = 0; i < n; i++) h = h * 33 + (unsigned char)s[i];
	Name **b = &names[h & (cnames - 1)];
	for (Name *p = *b; p; p = p->next)
		if (p->len == n && !memcmp(p->s, s, n)) return p;
	Name *p = mk(sizeof *p);
	p->s = mk(n + 1);
	memcpy(p->s, s, n);
	p->len = n;
	p->next = *b;
	*b = p;
	nnames++;
	return p;
}

Name *name(const char *s) { return intern(s, strlen(s)); }

static bool is(Tok *t, const char *s) { return !strcmp(t->s, s) && t->kind != T_EOF; }
static bool idstart(int c) { return isalpha(c) || c == '_' || c >= 128; }
static bool idchar(int c) { return isalnum(c) || c == '_' || c >= 128; }

// Joins lines ending in \. The newlines go after the joined line, so later lines keep their numbers
static void splice(char *p) {
	char *q = p;
	int n = 0;
	while (*p) {
		if (p[0] == '\\' && p[1] == '\n') { p += 2; n++; }
		else if (p[0] == '\\' && p[1] == '\r' && p[2] == '\n') { p += 3; n++; }
		else if (*p == '\n') {
			*q++ = *p++;
			for (; n; n--) *q++ = '\n';
		} else *q++ = *p++;
	}
	for (; n; n--) *q++ = '\n';
	*q = 0;
}

static const char *const puncts[] = {
	"%:%:", "...", "<<=", ">>=", "->", "++", "--", "<<", ">>", "<=", ">=", "==", "!=", "&&", "||", "*=", "/=", "%=",
	"+=", "-=", "&=", "^=", "|=", "##", "<:", ":>", "<%", "%>", "%:", 0
};
static const char *const digraphs[] = { "%:%:", "##", "<:", "[", ":>", "]", "<%", "{", "%>", "}", "%:", "#", 0 };

static Tok *tokenize(char *p, char *file) {
	Tok head = {0}, *cur = &head;
	int line = 1;
	bool bol = true, space = false;
	for (;;) {
		if (*p == '\n') { p++; line++; bol = true; space = false; continue; }
		if (*p == ' ' || *p == '\t' || *p == '\f' || *p == '\v' || *p == '\r') { p++; space = true; continue; }
		if (p[0] == '/' && p[1] == '/') { while (*p && *p != '\n') p++; space = true; continue; }
		if (p[0] == '/' && p[1] == '*') {
			Tok at = { .file = file, .line = line };
			for (p += 2; !(p[0] == '*' && p[1] == '/'); p++) {
				if (!*p) die(&at, "comment has no end");
				if (*p == '\n') line++;
			}
			p += 2;
			space = true;
			continue;
		}
		Tok *t = mk(sizeof *t);
		t->file = file;
		t->line = line;
		t->bol = bol;
		t->space = space;
		bol = space = false;
		cur = cur->next = t;
		if (!*p) {
			t->kind = T_EOF;
			t->s = "";
			t->bol = true;
			return head.next;
		}
		char *s = p;
		unsigned char c = *p;
		int pre = c == 'u' && p[1] == '8' && p[2] == '"' ? 2 : (c == 'L' || c == 'u' || c == 'U') && (p[1] == '"' || p[1] == '\'') ? 1 : 0;
		if (p[pre] == '"' || p[pre] == '\'') {
			char q = p[pre];
			for (p += pre + 1; *p != q; p++) {
				// a lone ' is fine in text that's skipped, so it's an error only when used
				if (!*p || *p == '\n') break;
				if (*p == '\\' && p[1] && p[1] != '\n') p++;
			}
			t->kind = q == '"' ? T_STR : T_CHAR;
			if (*p == q) p++;
			else t->kind = T_PUNCT;
		} else if (isdigit(c) || (c == '.' && isdigit((unsigned char)p[1]))) {
			t->kind = T_PPNUM;
			while (idchar((unsigned char)*p) || *p == '.')
				if (strchr("eEpP", *p) && (p[1] == '+' || p[1] == '-')) p += 2;
				else p++;
		} else if (idstart(c)) {
			t->kind = T_ID;
			while (idchar((unsigned char)*p)) p++;
			t->name = intern(s, p - s);
			t->s = t->name->s;
			continue;
		} else {
			t->kind = T_PUNCT;
			p++;
			for (int i = 0; puncts[i]; i++)
				if (!strncmp(s, puncts[i], strlen(puncts[i]))) {
					p = s + strlen(puncts[i]);
					for (int j = 0; digraphs[j]; j += 2)
						if (!strcmp(puncts[i], digraphs[j])) t->s = (char *)digraphs[j + 1];
					break;
				}
		}
		if (!t->s) t->s = intern(s, p - s)->s;
	}
}

static Tok *copy(Tok *t) {
	Tok *n = mk(sizeof *n);
	*n = *t;
	n->next = NULL;
	return n;
}

static Tok *eoftok(Tok *t) {
	Tok *n = copy(t);
	n->kind = T_EOF;
	n->s = "";
	n->bol = true;
	return n;
}

static bool hidden(Hide *h, Name *n) {
	for (; h; h = h->next)
		if (h->name == n) return true;
	return false;
}

static Hide *hide(Hide *h, Name *n) {
	if (hidden(h, n)) return h;
	Hide *x = mk(sizeof *x);
	x->next = h;
	x->name = n;
	return x;
}

static Hide *hideall(Hide *a, Hide *b) {
	for (; a; a = a->next) b = hide(b, a->name);
	return b;
}

// What's in both
static Hide *hideboth(Hide *a, Hide *b) {
	Hide *r = NULL;
	for (; a; a = a->next)
		if (hidden(b, a->name)) r = hide(r, a->name);
	return r;
}

static Tok *skipline(Tok *t) {
	if (!t->bol) warn(t, "extra text after the directive");
	while (!t->bol) t = t->next;
	return t;
}

// The rest of the line from *t, ending in a T_EOF
static Tok *takeline(Tok **t) {
	Tok head = {0}, *cur = &head, *p = *t;
	for (; !p->bol; p = p->next) cur = cur->next = copy(p);
	cur->next = eoftok(p);
	*t = p;
	return head.next;
}

static char *quoted(const char *s) {
	Buf b = {0};
	put1(&b, '"');
	for (; *s; s++) {
		if (*s == '"' || *s == '\\') put1(&b, '\\');
		put1(&b, *s);
	}
	put1(&b, '"');
	put1(&b, 0);
	return (char *)b.p;
}

// The text of t up to its T_EOF, as # has it
static char *text(Tok *t) {
	Buf b = {0};
	for (Tok *p = t; p->kind != T_EOF; p = p->next) {
		if (p != t && (p->space || p->bol)) put1(&b, ' ');
		putn(&b, p->s, strlen(p->s));
	}
	put1(&b, 0);
	return (char *)b.p;
}

static Tok *strtok1(Tok *at, char *s) {
	Tok *t = copy(at);
	t->kind = T_STR;
	t->s = s;
	t->name = NULL;
	return t;
}

static Tok *numtok(Tok *at, int v) {
	Tok *t = copy(at);
	t->kind = T_PPNUM;
	t->s = fmt("%d", v);
	t->name = NULL;
	return t;
}

static char *stringize(Tok *arg) {
	Buf b = {0};
	for (Tok *p = arg; p->kind != T_EOF; p = p->next) {
		if (p != arg && (p->space || p->bol)) put1(&b, ' ');
		for (char *s = p->s; *s; s++) {
			if ((p->kind == T_STR || p->kind == T_CHAR) && (*s == '"' || *s == '\\')) put1(&b, '\\');
			put1(&b, *s);
		}
	}
	put1(&b, 0);
	char *r = mk(b.n + 2);
	sprintf(r, "\"%s\"", (char *)b.p);
	return r;
}

static Tok *paste(Tok *a, Tok *b) {
	char *s = fmt("%s%s", a->s, b->s);
	Tok *t = tokenize(s, a->file);
	if (t->kind == T_EOF || t->next->kind != T_EOF) die(a, "'%s' & '%s' don't join to one token", a->s, b->s);
	t->line = a->line;
	t->bol = a->bol;
	t->space = a->space;
	t->hide = a->hide;
	t->next = NULL;
	return t;
}

static Tok *expandall(Tok *t);

static int param(Macro *m, Tok *t) {
	if (t->kind == T_ID)
		for (int i = 0; i < m->np; i++)
			if (m->par[i] == t->name) return i;
	return -1;
}

// m's body with its args put in
static Tok *subst(Macro *m, Tok **args, Tok *at) {
	Tok head = {0}, *cur = &head, **done = mk((m->np + 1) * sizeof *done);
	for (Tok *t = m->body; t->kind != T_EOF; t = t->next) {
		int i;
		if (m->fn && is(t, "#")) {
			t = t->next;
			i = param(m, t);
			if (i < 0) die(at, "# isn't before a parameter");
			Tok *s = strtok1(t, stringize(args[i]));
			s->space = true;
			cur = cur->next = s;
			continue;
		}
		if (is(t, "##") && cur != &head) {
			t = t->next;
			i = param(m, t);
			if (i < 0) {
				Tok *n = cur->kind == T_EOF ? copy(t) : paste(cur, t);
				n->next = NULL;
				*cur = *n;
			} else if (args[i]->kind != T_EOF) {
				Tok *n = cur->kind == T_EOF ? copy(args[i]) : paste(cur, args[i]);
				*cur = *n;
				cur->next = NULL;
				for (Tok *p = args[i]->next; p->kind != T_EOF; p = p->next) cur = cur->next = copy(p);
			}
			continue;
		}
		i = param(m, t);
		if (i >= 0) {
			bool glue = is(t->next, "##");
			Tok *a = args[i];
			if (!glue) a = done[i] ? done[i] : (done[i] = expandall(a));
			bool first = true;
			// nothing to join to is kept as an empty token, dropped below
			if (glue && a->kind == T_EOF) cur = cur->next = eoftok(t);
			for (; a->kind != T_EOF; a = a->next) {
				cur = cur->next = copy(a);
				if (first) { cur->space = t->space; cur->bol = false; }
				first = false;
			}
			continue;
		}
		cur = cur->next = copy(t);
	}
	cur->next = eoftok(at);
	for (Tok *p = &head; p->next && p->next->next;)
		if (p->next->kind == T_EOF) p->next = p->next->next;
		else p = p->next;
	return head.next;
}

// Expands the macro at *t, if it's one. *t is then what replaces it, with what follows it
static bool expand(Tok **tp) {
	Tok *t = *tp;
	if (t->kind != T_ID || !t->name->macro || hidden(t->hide, t->name)) return false;
	Macro *m = t->name->macro;
	Tok *out, *rest;
	Hide *h;
	if (m->special) {
		out = m->special == 1 ? strtok1(t, quoted(t->file)) : numtok(t, t->line);
		out->next = t->next;
		*tp = out;
		return true;
	}
	if (!m->fn) {
		out = subst(m, NULL, t);
		rest = t->next;
		h = hide(t->hide, t->name);
	} else {
		Tok *p = t->next;
		if (!is(p, "(")) return false;
		Tok **args = mk((m->np + 1) * sizeof *args);
		p = p->next;
		int n = 0;
		for (;; n++) {
			Tok head = {0}, *cur = &head;
			int depth = 0;
			bool rest1 = m->va && n == m->np - 1;
			for (; depth || !(is(p, ")") || (is(p, ",") && !rest1)); p = p->next) {
				if (p->kind == T_EOF) die(t, "no ) after the args of %s", t->s);
				if (is(p, "(")) depth++;
				if (is(p, ")")) depth--;
				cur = cur->next = copy(p);
			}
			cur->next = eoftok(p);
			if (n < m->np) args[n] = head.next;
			else if (n || head.next->kind != T_EOF) die(t, "too many args for %s", t->s);
			if (is(p, ")")) break;
			p = p->next;
		}
		if (m->np) n++;
		if (m->va && n == m->np - 1) args[n++] = eoftok(p);
		if (n < m->np) die(t, "too few args for %s", t->s);
		out = subst(m, args, t);
		rest = p->next;
		h = hide(hideboth(t->hide, p->hide), t->name);
	}
	Tok **end = &out;
	for (Tok *p = out; p->kind != T_EOF; p = p->next) {
		p->hide = hideall(h, p->hide);
		// errors & __LINE__ give the place it was used
		p->file = t->file;
		p->line = t->line;
		end = &p->next;
	}
	*end = rest;
	if (out != rest) {
		out->bol = t->bol;
		out->space = t->space;
	} else if (t->bol && !rest->bol) {
		out = copy(rest);
		out->next = rest->next;
		out->bol = true;
	}
	*tp = out;
	return true;
}

static Tok *expandall(Tok *t) {
	Tok head = {0}, *cur = &head;
	for (;;) {
		if (expand(&t)) continue;
		cur = cur->next = copy(t);
		if (t->kind == T_EOF) return head.next;
		t = t->next;
	}
}

// #if's expressions, by precedence
typedef struct { i64 v; bool uns; } Val;
static Tok *et;
static i64 number(Tok *t, Type **ty, double *f);
static i64 charval(Tok *t, Type **ty);

static int prec(const char *s) {
	static const char *const ops[] = { "||", "&&", "|", "^", "&", "==", "!=", "<", "<=", ">", ">=", "<<", ">>", "+", "-", "*", "/", "%", 0 };
	static const char of[] = { 2, 3, 4, 5, 6, 7, 7, 8, 8, 8, 8, 9, 9, 10, 10, 11, 11, 11 };
	for (int i = 0; ops[i]; i++)
		if (!strcmp(s, ops[i])) return of[i];
	return 0;
}

static Val value(int min, bool live);

static Val unary(bool live) {
	Tok *t = et;
	Val v = {0};
	Type *ty;
	et = et->next;
	if (is(t, "(")) {
		v = value(0, live);
		if (!is(et, ")")) die(t, "no ) for this (");
		et = et->next;
	} else if (is(t, "-")) { v = unary(live); v.v = -(u64)v.v; }
	else if (is(t, "+")) v = unary(live);
	else if (is(t, "~")) { v = unary(live); v.v = ~v.v; }
	else if (is(t, "!")) { v = unary(live); v.v = !v.v; v.uns = false; }
	else if (t->kind == T_PPNUM) {
		double f;
		v.v = number(t, &ty, &f);
		if (isflo(ty)) die(t, "#if needs whole numbers");
		v.uns = v.v < 0 || strpbrk(t->s, "uU");
	} else if (t->kind == T_CHAR) v.v = charval(t, &ty);
	else if (t->kind != T_ID) die(t, "#if expression expected");
	return v;
}

static Val value(int min, bool live) {
	Val a = unary(live);
	for (;;) {
		Tok *op = et;
		const char *s = op->s;
		if (is(op, "?") && min <= 1) {
			et = et->next;
			Val x = value(0, live && a.v);
			if (!is(et, ":")) die(op, "? has no :");
			et = et->next;
			Val y = value(1, live && !a.v);
			bool u = x.uns || y.uns;
			a = a.v ? x : y;
			a.uns = u;
			continue;
		}
		int p = prec(s);
		if (!p || p <= min) return a;
		et = et->next;
		bool l = live && !(p == 2 ? a.v != 0 : p == 3 ? a.v == 0 : 0);
		Val b = value(p, l);
		bool u = a.uns || b.uns;
		u64 x = a.v, y = b.v;
		i64 r;
		switch (s[0]) {
		case '|': r = s[1] ? x || y : x | y; break;
		case '&': r = s[1] ? x && y : x & y; break;
		case '^': r = x ^ y; break;
		case '=': r = x == y; break;
		case '!': r = x != y; break;
		case '+': r = x + y; break;
		case '-': r = x - y; break;
		case '*': r = x * y; break;
		case '/': case '%':
			if (!y) {
				if (l) die(op, "division by 0");
				r = 0;
			} else if (y == -1ull && !u) r = s[0] == '/' ? -x : 0;
			else if (s[0] == '/') r = u ? x / y : a.v / b.v;
			else r = u ? x % y : a.v % b.v;
			break;
		default: // < & >
			if (s[1] == s[0]) r = s[0] == '<' ? x << (y & 63) : a.uns ? x >> (y & 63) : a.v >> (y & 63);
			else {
				int c = u ? (x > y) - (x < y) : (a.v > b.v) - (a.v < b.v);
				r = s[0] == '<' ? s[1] ? c <= 0 : c < 0 : s[1] ? c >= 0 : c > 0;
			}
		}
		a.v = r;
		a.uns = p == 9 ? a.uns : p > 8 || (p > 3 && p < 7) ? u : false;
	}
}

static bool condition(Tok **tp, Tok *at) {
	Tok *t = takeline(tp), head = {0}, *cur = &head;
	for (; t->kind != T_EOF; t = t->next) {
		if (!is(t, "defined")) { cur = cur->next = copy(t); continue; }
		bool par = is(t->next, "(");
		Tok *n = par ? t->next->next : t->next;
		if (n->kind != T_ID || (par && !is(n->next, ")"))) die(t, "defined needs a name");
		cur = cur->next = numtok(t, n->name->macro != NULL);
		t = par ? n->next : n;
	}
	cur->next = t;
	et = expandall(head.next);
	if (et->kind == T_EOF) die(at, "#if has no expression");
	Val v = value(0, true);
	if (et->kind != T_EOF) die(et, "extra text in #if");
	return v.v != 0;
}

// An #if we're in: whether a branch was taken yet, & whether #else was seen
typedef struct Cond { struct Cond *next; bool taken, els; Tok *at; } Cond;
static Cond *conds;

// The #elif, #else or #endif for this level
static Tok *skipcond(Tok *t) {
	int depth = 0;
	for (; t->kind != T_EOF; t = t->next) {
		if (!t->bol || !is(t, "#") || t->next->bol) continue;
		Tok *d = t->next;
		if (is(d, "if") || is(d, "ifdef") || is(d, "ifndef")) depth++;
		else if (is(d, "endif") && !depth--) return t;
		else if (!depth && (is(d, "elif") || is(d, "else"))) return t;
	}
	return t;
}

static bool samebody(Macro *a, Macro *b) {
	if (a->special || b->special || a->fn != b->fn || a->va != b->va || a->np != b->np) return false;
	for (int i = 0; i < a->np; i++)
		if (a->par[i] != b->par[i]) return false;
	Tok *x = a->body, *y = b->body;
	for (; x->kind != T_EOF && y->kind != T_EOF; x = x->next, y = y->next)
		if (strcmp(x->s, y->s) || (x != a->body && x->space != y->space)) return false;
	return x->kind == y->kind;
}

static void define(Tok **tp) {
	Tok *t = *tp;
	if (t->kind != T_ID || t->bol || is(t, "defined")) die(t, "#define needs a name");
	Name *n = t->name;
	Macro *m = mk(sizeof *m);
	t = t->next;
	if (is(t, "(") && !t->space && !t->bol) {
		m->fn = true;
		m->par = mk(128 * sizeof *m->par);
		t = t->next;
		while (!is(t, ")")) {
			if (m->np && !is(t, ",")) die(t, ", expected");
			if (m->np) t = t->next;
			if (m->np == 127) die(t, "too many parameters");
			if (is(t, "...")) { m->va = true; m->par[m->np++] = name("__VA_ARGS__"); t = t->next; break; }
			if (t->kind != T_ID || t->bol) die(t, "parameter name expected");
			m->par[m->np++] = t->name;
			t = t->next;
		}
		if (!is(t, ")")) die(t, ") expected");
		t = t->next;
	}
	m->body = takeline(&t);
	if (n->macro && !samebody(n->macro, m)) warn(*tp, "%s defined again, differently", n->s);
	n->macro = m;
	*tp = t;
}

static int level;

static Tok *include(Tok *at, char *f, bool quote, Tok *rest) {
	char *path = NULL;
	int len;
	char *d = NULL;
	if (f[0] == '/') d = readall(path = f, &len);
	else {
		if (quote) {
			char *sl = strrchr(at->file, '/');
			path = sl ? fmt("%.*s/%s", (int)(sl - at->file), at->file, f) : f;
			d = readall(path, &len);
		}
		for (int i = 0; !d && i < nincdirs; i++) d = readall(path = fmt("%s/%s", incdirs[i], f), &len);
	}
	if (!d) die(at, "%s: can't open it", f);
	if (++level > 200) die(at, "#include goes too deep");
	splice(d);
	Tok *t = tokenize(d, path);
	if (t->kind == T_EOF) { level--; return rest; }
	Tok *p = t;
	while (p->next->kind != T_EOF) p = p->next;
	// marks the end of the file for level
	p->next->kind = T_PUNCT;
	p->next->s = "\1";
	p->next->next = rest;
	return t;
}

static Tok *directives(Tok *t) {
	Tok head = {0}, *cur = &head;
	while (t->kind != T_EOF) {
		if (t->s[0] == '\1') { level--; t = t->next; continue; }
		if (!t->bol || !is(t, "#") || t->hide) {
			if (expand(&t)) continue;
			cur = cur->next = t;
			t = t->next;
			continue;
		}
		Tok *at = t = t->next;
		if (t->bol) continue;
		if (is(t, "include")) {
			t = t->next;
			Tok *l = takeline(&t);
			if (l->kind == T_ID) l = expandall(l);
			if (l->kind == T_STR && l->s[0] == '"') t = include(at, fmt("%.*s", (int)strlen(l->s) - 2, l->s + 1), true, t);
			else if (is(l, "<")) {
				Buf b = {0};
				for (l = l->next; !is(l, ">"); l = l->next) {
					if (l->kind == T_EOF) die(at, "#include has no >");
					if (b.n && l->space) put1(&b, ' ');
					putn(&b, l->s, strlen(l->s));
				}
				put1(&b, 0);
				t = include(at, (char *)b.p, false, t);
			} else die(at, "#include needs a file");
		} else if (is(t, "define")) { t = t->next; define(&t); }
		else if (is(t, "undef")) {
			t = t->next;
			if (t->kind != T_ID || t->bol) die(at, "#undef needs a name");
			t->name->macro = NULL;
			t = skipline(t->next);
		} else if (is(t, "if") || is(t, "ifdef") || is(t, "ifndef")) {
			Cond *c = mk(sizeof *c);
			c->next = conds;
			c->at = at;
			conds = c;
			t = t->next;
			if (is(at, "if")) c->taken = condition(&t, at);
			else {
				if (t->kind != T_ID || t->bol) die(at, "#%s needs a name", at->s);
				c->taken = (t->name->macro != NULL) == (at->s[2] == 'd');
				t = skipline(t->next);
			}
			if (!c->taken) t = skipcond(t);
		} else if (is(t, "elif")) {
			if (!conds || conds->els) die(at, "#elif without #if");
			t = t->next;
			if (conds->taken) t = skipcond(t);
			else if (condition(&t, at)) conds->taken = true;
			else t = skipcond(t);
		} else if (is(t, "else")) {
			if (!conds || conds->els) die(at, "#else without #if");
			conds->els = true;
			t = skipline(t->next);
			if (conds->taken) t = skipcond(t);
			conds->taken = true;
		} else if (is(t, "endif")) {
			if (!conds) die(at, "#endif without #if");
			conds = conds->next;
			t = skipline(t->next);
		} else if (is(t, "error")) {
			t = t->next;
			die(at, "#error %s", text(takeline(&t)));
		} else if (is(t, "pragma")) {
			t = t->next;
			takeline(&t);
		} else if (is(t, "line") || t->kind == T_PPNUM) {
			if (is(t, "line")) t = t->next;
			Tok *l = expandall(takeline(&t));
			if (l->kind != T_PPNUM) die(at, "#line needs a number");
			int d = atoi(l->s) - t->line;
			char *f = NULL;
			if (l->next->kind == T_STR) f = fmt("%.*s", (int)strlen(l->next->s) - 2, l->next->s + 1);
			// the rest of this file has new numbers
			char *was = t->file;
			for (Tok *p = t; p && p->file == was; p = p->next) {
				p->line += d;
				if (f) p->file = f;
				if (p->s[0] == '\1') break;
			}
		} else die(at, "#%s isn't known", at->s);
	}
	if (conds) die(conds->at, "#%s has no #endif", conds->at->s);
	cur->next = t;
	return head.next;
}

void cmdmacro(char *def, bool undef) {
	if (undef) { name(def)->macro = NULL; return; }
	char *eq = strchr(def, '=');
	char *s = eq ? fmt("%.*s %s\n", (int)(eq - def), def, eq + 1) : fmt("%s 1\n", def);
	Tok *t = tokenize(s, "-D");
	t->bol = false;
	define(&t);
}

static const char *const keywords[] = {
	"1return", "1if", "1else", "1for", "1while", "1do", "1switch", "1case", "1default", "1break", "1continue", "1goto", "1sizeof",
	"1_Alignof", "1_Generic", "1__asm__", "2void", "2_Bool", "2char", "2short", "2int", "2long", "2float", "2double", "2signed", "2unsigned",
	"2struct", "2union", "2enum", "2typedef", "2static", "2extern", "2register", "2auto", "2inline", "2_Noreturn", "2const",
	"2volatile", "2restrict", "2_Atomic", "2_Alignas", "2_Thread_local", "2_Static_assert", "2_Import", 0
};

// Called before each file
void ppinit(void) {
	for (int i = 0; i < cnames; i++)
		for (Name *p = names[i]; p; p = p->next) p->macro = NULL;
	for (int i = 0; keywords[i]; i++) name(keywords[i] + 1)->kw = keywords[i][0] - '0';
	cmdmacro("__STDC__", false);
	cmdmacro("__STDC_HOSTED__", false);
	cmdmacro("__STDC_VERSION__=201710L", false);
	cmdmacro("__STDC_UTF_16__", false);
	cmdmacro("__STDC_UTF_32__", false);
	cmdmacro("__STDC_ISO_10646__=201706L", false);
	cmdmacro("__STDC_NO_COMPLEX__", false);
	cmdmacro("__STDC_NO_THREADS__", false);
	cmdmacro("__STDC_NO_ATOMICS__", false);
	cmdmacro("__waxos__", false);
	time_t now = time(NULL);
	char b[64];
	strftime(b, sizeof b, "__DATE__=\"%b %e %Y\"", localtime(&now));
	cmdmacro(b, false);
	strftime(b, sizeof b, "__TIME__=\"%H:%M:%S\"", localtime(&now));
	cmdmacro(b, false);
	Macro *m = mk(sizeof *m);
	m->special = 1;
	name("__FILE__")->macro = m;
	m = mk(sizeof *m);
	m->special = 2;
	name("__LINE__")->macro = m;
}

Tok *preprocess(char *path) {
	int len;
	char *d = readall(path, &len);
	if (!d) fail("%s: can't read it", path);
	splice(d);
	return directives(tokenize(d, path));
}

// Whether two tokens from macros would read as something else with no space between
static bool apart(Tok *a, Tok *b) {
	unsigned char x = a->s[strlen(a->s) - 1], y = b->s[0];
	return (idchar(x) && idchar(y)) || (ispunct(x) && ispunct(y) && !strchr("()[]{};,", x) && !strchr("()[]{};,", y))
		|| (a->kind == T_PPNUM && strchr(".+-", y)) || (x == '.' && isdigit(y));
}

// For -E
void printtoks(Tok *t, FILE *f) {
	bool first = true;
	for (Tok *last = NULL; t->kind != T_EOF; last = t, t = t->next) {
		if (!first && t->bol) putc('\n', f);
		else if (t->space) putc(' ', f);
		else if (!first && apart(last, t)) putc(' ', f);
		fputs(t->s, f);
		first = false;
	}
	putc('\n', f);
}

// Numbers, characters & strings

static i64 number(Tok *t, Type **ty, double *f) {
	char *s = t->s, *e;
	bool hex = s[0] == '0' && (s[1] == 'x' || s[1] == 'X');
	if (strchr(s, '.') || strpbrk(s, hex ? "pP" : "eE")) {
		*f = strtod(s, &e);
		*ty = &tdouble;
		if (!strcmp(e, "f") || !strcmp(e, "F")) { *f = strtof(s, &e); *ty = &tfloat; }
		else if (!strcmp(e, "l") || !strcmp(e, "L")) *ty = &tldouble;
		else if (*e) die(t, "%s isn't a number", s);
		return 0;
	}
	int base = hex ? 16 : s[0] == '0' ? 8 : 10;
	u64 v = 0;
	char *p = hex ? s + 2 : s;
	for (; isxdigit((unsigned char)*p); p++) {
		int d = isdigit((unsigned char)*p) ? *p - '0' : tolower(*p) - 'a' + 10;
		if (d >= base) break;
		if (v > (~0ull - d) / base) die(t, "%s is too large", s);
		v = v * base + d;
	}
	bool u = false;
	int l = 0;
	for (e = p; *e; e++) {
		if ((*e == 'u' || *e == 'U') && !u) u = true;
		else if ((*e == 'l' || *e == 'L') && !l) { l = 1; if (e[1] == *e) { l = 2; e++; } }
		else break;
	}
	if (*e || (hex && p == s + 2)) die(t, "%s isn't a number", s);
	// the first of int, long & long long that holds it. The first two have the same size
	bool dec = base == 10;
	if (l < 2 && v <= 0x7fffffff) *ty = u ? l ? &tulong : &tuint : l ? &tlong : &tint;
	else if (l < 2 && v <= 0xffffffff && (u || !dec)) *ty = l ? &tulong : &tuint;
	else *ty = u || v > 0x7fffffffffffffffull ? &tullong : &tllong;
	return v;
}

static int utf8(Buf *b, unsigned c) {
	int n = b->n;
	if (c < 0x80) put1(b, c);
	else if (c < 0x800) { put1(b, 0xc0 | c >> 6); put1(b, 0x80 | (c & 63)); }
	else if (c < 0x10000) { put1(b, 0xe0 | c >> 12); put1(b, 0x80 | (c >> 6 & 63)); put1(b, 0x80 | (c & 63)); }
	else { put1(b, 0xf0 | c >> 18); put1(b, 0x80 | (c >> 12 & 63)); put1(b, 0x80 | (c >> 6 & 63)); put1(b, 0x80 | (c & 63)); }
	return b->n - n;
}

// One character at *p, taking \ escapes. *byte is false for one given by its Unicode number
static unsigned onechar(Tok *t, char **p, bool *byte) {
	char *s = *p;
	*byte = true;
	if (*s != '\\') { *p = s + 1; return (unsigned char)*s; }
	s++;
	unsigned v = 0;
	if (*s >= '0' && *s <= '7') {
		for (int i = 0; i < 3 && *s >= '0' && *s <= '7'; i++) v = v * 8 + *s++ - '0';
	} else if (*s == 'x' || *s == 'u' || *s == 'U') {
		int n = *s == 'u' ? 4 : *s == 'U' ? 8 : 100, i = 0;
		*byte = *s++ == 'x';
		for (; i < n && isxdigit((unsigned char)*s); s++, i++) v = v * 16 + (isdigit((unsigned char)*s) ? *s - '0' : tolower(*s) - 'a' + 10);
		if (!i || (!*byte && i < n)) die(t, "bad \\ escape");
	} else {
		char *e = strchr("a\ab\bf\fn\nr\rt\tv\v\\\\''\"\"??", *s);
		if (!e || !*s) die(t, "\\%c isn't an escape", *s);
		v = e[1];
		s++;
	}
	*p = s;
	return v;
}

// One whole character at *p, joining UTF-8 bytes
static unsigned wide(Tok *t, char **p) {
	bool byte;
	if ((unsigned char)**p < 0xc0) return onechar(t, p, &byte);
	unsigned char c = *(*p)++;
	int n = c < 0xe0 ? 1 : c < 0xf0 ? 2 : 3;
	unsigned v = c & (0x3f >> n);
	while (n-- && ((unsigned char)**p & 0xc0) == 0x80) v = v << 6 | (*(*p)++ & 63);
	return v;
}

static i64 charval(Tok *t, Type **ty) {
	char *p = t->s, *e = p + strlen(p) - 1;
	if (*p != '\'') {
		*ty = *p == 'L' ? &tint : *p == 'u' ? &tushort : &tuint;
		p += 2;
		if (p == e) die(t, "empty character");
		unsigned v = wide(t, &p);
		if (p != e) die(t, "more than one character");
		return *ty == &tushort ? (unsigned short)v : *ty == &tint ? (int)v : (i64)v;
	}
	*ty = &tint;
	if (++p == e) die(t, "empty character");
	int n = 0;
	unsigned v = 0;
	while (p < e) {
		bool byte;
		unsigned c = onechar(t, &p, &byte);
		if (byte) { v = v << 8 | (c & 255); n++; }
		else {
			Buf b = {0};
			n += utf8(&b, c);
			for (int i = 0; i < b.n; i++) v = v << 8 | b.p[i];
		}
	}
	return n == 1 ? (signed char)v : (int)v;
}

// Joins the strings from t on into t
static void joinstr(Tok *t) {
	char k = 0;
	Tok *end = t;
	for (; end->kind == T_STR; end = end->next) {
		char c = end->s[0] == '"' ? 0 : end->s[1] == '8' ? '8' : end->s[0];
		if (c && k && c != k) die(end, "strings of different kinds can't join");
		if (c) k = c;
	}
	Type *et = k == 'L' ? &tint : k == 'u' ? &tushort : k == 'U' ? &tuint : &tchar;
	int es = size(et);
	Buf b = {0};
	for (Tok *p = t; p != end; p = p->next) {
		char *s = strchr(p->s, '"') + 1, *e = p->s + strlen(p->s) - 1;
		while (s < e) {
			if (es == 1) {
				bool byte;
				unsigned c = onechar(p, &s, &byte);
				if (byte) put1(&b, c); else utf8(&b, c);
				continue;
			}
			unsigned c = wide(p, &s);
			if (es == 2 && c > 0xffff) {
				unsigned h = 0xd800 + ((c - 0x10000) >> 10);
				put1(&b, h); put1(&b, h >> 8);
				c = 0xdc00 + ((c - 0x10000) & 0x3ff);
			}
			for (int i = 0; i < es; i++) put1(&b, c >> i * 8);
		}
	}
	for (int i = 0; i < es; i++) put1(&b, 0);
	t->str = (char *)b.p;
	t->ty = arrayof(et, b.n / es);
	t->next = end;
}

// Turns the preprocessor's tokens into the parser's
Tok *lexed(Tok *t) {
	for (Tok *p = t; p->kind != T_EOF; p = p->next) {
		if (p->kind == T_ID && p->name->kw) p->kind = T_KW;
		else if (p->kind == T_PPNUM) { p->kind = T_NUM; p->v = number(p, &p->ty, &p->f); }
		else if (p->kind == T_CHAR) { p->kind = T_NUM; p->v = charval(p, &p->ty); }
		else if (p->kind == T_STR) joinstr(p);
		else if (p->kind == T_PUNCT && (p->s[0] == '"' || p->s[0] == '\'')) die(p, "no closing %c", p->s[0]);
	}
	return t;
}
