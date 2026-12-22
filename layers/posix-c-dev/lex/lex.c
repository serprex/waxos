// lex [-t] [-n|-v] [file..]: makes scanners
// Makes a scanner in C, lex.yy.c or stdout with -t, from patterns & what to do for each. -v says how large it is.
// The patterns become one DFA, whose table is kept small by having states only list how they differ from another.
// As POSIX has it, & unlike flex, {m,n} repeats all before it: ab{2} is abab, & a(b{2}) is abb.
// Patterns match bytes. Table sizes, as %p 5000, are read & ignored: all tables grow.
#include "../gen.h"

static Buf src;
static char *p;
static char **names;         // of the files, & where each starts in src
static int *starts, nfile;
static bool tostdout, stats, quiet, isarray, reject, vartail, anytail;

static Buf defs, locals, acts, rest;

typedef struct Def { struct Def *next; char *name, *text; int line; } Def;
static Def *subst;

typedef struct { char *name; bool only; } Cond;
static Cond *conds;
static int ncond, ccond;

// A pattern as a tree
enum { EMPTY, SET, CAT, ALT, STAR, PLUS, OPT, REP };
typedef struct Re { int op, a, b; struct Re *l, *r; } Re;   // a & b: the set, or REP's counts, b -1 for no end

typedef struct { Re *re, *tail; bool bol, *in; int line, trail; const char *file; bool used; } Rule;
static Rule *rules;          // from 1
static int nrule = 1, crule;

static void at(void);

static void adv(int n) {
	while (n--) if (*p++ == '\n') { line++; at(); }
}
// Sets file & line when one file ends & the next starts
static void at(void) {
	for (int i = 1; i < nfile; i++)
		if (p - src.s == starts[i]) { file = names[i]; line = 1; }
}

// ---- sets of characters

typedef struct { unsigned char in[256]; } Set;
static Set *sets;
static int nset, cset;

static Re *node(int op, Re *l, Re *r) {
	Re *n = get(1, sizeof *n);
	n->op = op;
	n->l = l;
	n->r = r;
	return n;
}
static Re *setnode(Set *s) {
	Re *n = node(SET, NULL, NULL);
	for (n->a = 0; n->a < nset; n->a++) if (!memcmp(&sets[n->a], s, sizeof *s)) return n;
	sets = more(sets, nset, &cset, sizeof *sets);
	sets[nset++] = *s;
	return n;
}
static Re *charnode(int c) {
	Set s = {0};
	s.in[c & 255] = 1;
	return setnode(&s);
}

// ---- patterns

static char *q;              // where we are in one
static int depth;

static Re *alt(void);

static int esc(void) {
	if (!*q || *q == '\n') die("a pattern can't end with \\");
	return escape(&q);
}

static bool inclass(const char *name, int len, int c) {
	static const struct { const char *name; int (*is)(int); } all[] = {
		{ "alnum", isalnum }, { "alpha", isalpha }, { "blank", isblank }, { "cntrl", iscntrl }, { "digit", isdigit },
		{ "graph", isgraph }, { "lower", islower }, { "print", isprint }, { "punct", ispunct }, { "space", isspace },
		{ "upper", isupper }, { "xdigit", isxdigit }
	};
	for (int i = 0; i < 12; i++)
		if ((int)strlen(all[i].name) == len && !memcmp(all[i].name, name, len)) return c < 128 && all[i].is(c);
	die("there's no class [:%.*s:]", len, name);
}

// One character of a bracket expression, or -1 if it was a class, which is put in s
static int member(Set *s) {
	if (*q == '[' && (q[1] == ':' || q[1] == '=' || q[1] == '.')) {
		char end[3] = { q[1], ']', 0 }, *e = strstr(q + 2, end), *w = q + 2;
		if (e && !memchr(q, '\n', e - q)) {
			int len = e - w;
			q = e + 2;
			if (end[0] == ':') {
				for (int c = 0; c < 256; c++) s->in[c] |= inclass(w, len, c);
				return -1;
			}
			if (len != 1) die("[%c%.*s%c] isn't one character", end[0], len, w, end[0]);
			if (end[0] == '.') return (unsigned char)*w;
			s->in[(unsigned char)*w] = 1;
			return -1;
		}
	}
	if (*q == '\\') { q++; return esc() & 255; }
	return (unsigned char)*q++;
}

static Re *bracket(void) {
	Set s = {0};
	q++;
	bool not = *q == '^';
	if (not) q++;
	for (bool one = true; one || *q != ']'; one = false) {
		if (!*q || *q == '\n') die("this [ has no ]");
		int c = member(&s);
		if (c >= 0 && *q == '-' && q[1] != ']' && q[1] && q[1] != '\n') {
			q++;
			int to = member(&s);
			if (to < 0) die("a range can't end with a class");
			if (to < c) die("this range ends before it starts");
			for (; c <= to; c++) s.in[c] = 1;
		} else if (c >= 0) s.in[c] = 1;
	}
	q++;
	if (not) for (int c = 0; c < 256; c++) s.in[c] = !s.in[c];
	return setnode(&s);
}

// Whether what's left is the end of the pattern. One in a definition ends with its text
static bool over(void) { return !*q || *q == '\n' || (!depth && (*q == ' ' || *q == '\t')); }

static Re *one(void) {
	int c = (unsigned char)*q;
	Re *r = NULL;
	if (c == '"') {
		for (q++; *q != '"';) {
			if (!*q || *q == '\n') die("this \" has no end");
			int v = (unsigned char)*q++;
			Re *n = charnode(v == '\\' ? esc() : v);
			r = r ? node(CAT, r, n) : n;
		}
		q++;
		return r ? r : node(EMPTY, NULL, NULL);
	}
	if (c == '[') return bracket();
	if (c == '(') {
		q++;
		r = alt();
		if (*q != ')') die("this ( has no )");
		q++;
		return r;
	}
	if (c == '{') {
		int n = 1;
		while (idchar(q[n]) || q[n] == '-') n++;
		if (q[n] != '}') die("this { has no }");
		Def *d = subst;
		while (d && ((int)strlen(d->name) != n - 1 || memcmp(d->name, q + 1, n - 1))) d = d->next;
		if (!d) die("{%.*s} isn't defined", n - 1, q + 1);
		char *was = q + n + 1;
		if (++depth > 50) die("{%s} has itself in it", d->name);
		q = d->text;
		r = alt();
		if (*q) die("in {%s}: %c can't be here", d->name, *q);
		depth--;
		q = was;
		return r;
	}
	if (strchr("*+?", c)) die("there's nothing before this %c", c);
	q++;
	if (c == '\\') return charnode(esc());
	if (c == '.') {
		Set s;
		memset(&s, 1, sizeof s);
		s.in['\n'] = 0;
		return setnode(&s);
	}
	return charnode(c);
}

static bool attail(void) {
	if (*q == '/') return true;
	if (*q != '$' || depth) return false;
	q++;
	bool e = over();
	q--;
	return e;
}

static Re *cat(void) {
	Re *r = NULL;
	while (!over() && *q != '|' && *q != ')' && !attail()) {
		if (*q == '{' && isdigit((unsigned char)q[1])) {
			if (!r) die("there's nothing before this {");
			r = node(REP, r, NULL);
			long m = strtol(q + 1, &q, 10), n = m;
			if (*q == ',') {
				q++;
				n = isdigit((unsigned char)*q) ? strtol(q, &q, 10) : -1;
			}
			if (*q != '}') die("this { has no }");
			if (m > 10000 || n > 10000) die("this is repeated too often");
			if (n >= 0 && n < m) die("{%ld,%ld} has its numbers the wrong way around", m, n);
			r->a = m;
			r->b = n;
			q++;
			continue;
		}
		Re *n = one();
		for (; *q == '*' || *q == '+' || *q == '?'; q++) n = node(*q == '*' ? STAR : *q == '+' ? PLUS : OPT, n, NULL);
		r = r ? node(CAT, r, n) : n;
	}
	return r ? r : node(EMPTY, NULL, NULL);
}

static Re *alt(void) {
	Re *r = cat();
	while (*q == '|') { q++; r = node(ALT, r, cat()); }
	return r;
}

// How long all that r matches is, or -1 if that differs
static int length(Re *r) {
	int a, b;
	switch (r->op) {
	case EMPTY: return 0;
	case SET: return 1;
	case CAT: a = length(r->l); b = length(r->r); return a < 0 || b < 0 ? -1 : a + b;
	case ALT: a = length(r->l); b = length(r->r); return a == b ? a : -1;
	case REP: a = length(r->l); return a == 0 ? 0 : a < 0 || r->a != r->b ? -1 : a * r->a;
	default: return length(r->l) ? -1 : 0;
	}
}

static int cond(const char *s, int n) {
	for (int i = 0; i < ncond; i++)
		if ((int)strlen(conds[i].name) == n && !memcmp(conds[i].name, s, n)) return i;
	return -1;
}

static void pattern(void) {
	rules = more(rules, nrule, &crule, sizeof *rules);
	Rule *r = &rules[nrule];
	*r = (Rule){ .line = line, .file = file };
	r->in = get(ncond, 1);
	q = p;
	depth = 0;
	for (int i = 0; i < ncond; i++) r->in[i] = !conds[i].only;
	if (*q == '<') {
		memset(r->in, 0, ncond);
		do {
			int n = strcspn(++q, ",>\n");
			int c = cond(q, n);
			if (c < 0) die("there's no start condition %.*s", n, q);
			r->in[c] = true;
			q += n;
		} while (*q == ',');
		if (*q++ != '>') die("this < has no >");
	}
	if (*q == '^') { r->bol = true; q++; }
	r->re = alt();
	if (*q == '$' && attail()) { q++; r->tail = charnode('\n'); }
	else if (*q == '/') {
		q++;
		r->tail = alt();
		if (*q == '/' || *q == '$') die("a pattern can only have one / or $");
	}
	if (!over()) die("%c can't be here in a pattern", *q);
	if (r->tail) {
		// how to find where the tail starts: from the end, from the start, or by looking for it
		int n = length(r->tail), m = length(r->re);
		anytail = true;
		r->trail = n >= 0 ? n : m >= 0 ? -m - 1 : INT_MAX;
		if (n < 0 && m < 0) vartail = true;
	}
	nrule++;
	p = q;
}

// ---- the file

static char *eol(char *s) { return s + strcspn(s, "\n"); }
static bool isblankline(void) { char *s = p + strspn(p, " \t\r\f\v"); return !*s || *s == '\n'; }

// Copies C up to the end of a line that isn't in braces or a comment. Looks for REJECT
static void copyc(Buf *b) {
	int open = 0, from = line;
	const char *name = file;
	while (*p && (*p != '\n' || open > 0)) {
		int n = quoted(p);
		if (!n && idstart(*p)) {
			while (idchar(p[n])) n++;
			if (n == 6 && !memcmp(p, "REJECT", 6)) reject = true;
		}
		if (!n) { open += brace(p); n = 1; }
		if (p[0] == '\\' && p[1] == '\n') n = 2;
		addn(b, p, n);
		adv(n);
	}
	if (open > 0) { line = from; file = name; die("this { has no }"); }
	adds(b, "\n");
	if (*p) adv(1);
}

// Copies from after a %{ line to the %} one
static void copyblock(Buf *b) {
	int from = line;
	const char *name = file;
	adv(eol(p) - p + (*eol(p) != 0));
	addline(b, line, file);
	while (strncmp(p, "%}", 2)) {
		if (!*p) { line = from; file = name; die("this %%{ has no %%}"); }
		char *e = eol(p);
		for (char *s = p; s < e;) {
			int n = 0;
			if (idstart(*s)) while (idchar(s[n])) n++;
			if (n == 6 && !memcmp(s, "REJECT", 6)) reject = true;
			s += n ? n : 1;
		}
		addn(b, p, e - p);
		adds(b, "\n");
		adv(e - p + (*e != 0));
	}
	adv(eol(p) - p + (*eol(p) != 0));
}

static char *word(void) {
	p += strspn(p, " \t");
	int n = strcspn(p, " \t\r\n");
	p += n;
	return copy(p - n, n);
}

static void addcond(char *name, bool only) {
	if (cond(name, strlen(name)) >= 0) die("there's already a start condition %s", name);
	conds = more(conds, ncond, &ccond, sizeof *conds);
	conds[ncond++] = (Cond){ name, only };
}

static void definitions(void) {
	addcond("INITIAL", false);
	for (;;) {
		if (!*p) die("there's no %%%%");
		if (!strncmp(p, "%%", 2)) break;
		if (isblankline()) { adv(eol(p) - p + (*eol(p) != 0)); continue; }
		if (!strncmp(p, "%{", 2)) { copyblock(&defs); continue; }
		if (*p == ' ' || *p == '\t' || !strncmp(p, "/*", 2)) {
			addline(&defs, line, file);
			copyc(&defs);
			continue;
		}
		if (*p == '%') {
			char *w = word() + 1;
			int k = strlen(w) == 1 && strchr("pnaeko", *w) ? *w : 0;
			if (!strcmp(w, "array")) isarray = true;
			else if (!strcmp(w, "pointer")) isarray = false;
			else if (k) {
				w = word();
				if (!*w || w[strspn(w, "0123456789")]) die("%%%c needs a number", k);
			} else if (strchr("sSxX", *w) && *w) {
				int n = 0;
				for (char *s; *(s = word()); n++) {
					if (!idstart(*s)) die("%s can't be a start condition's name", s);
					addcond(s, *w == 'x' || *w == 'X');
				}
				if (!n) die("%%%s needs a name", w);
			} else die("there's no %%%s", w);
			if (!isblankline()) die("there's more on this line than there should be");
		} else {
			Def *d = get(1, sizeof *d);
			if (!idstart(*p)) die("a definition was expected");
			d->name = word();
			p += strspn(p, " \t");
			char *e = eol(p);
			while (e > p && strchr(" \t\r", e[-1]) && !(e - 1 > p && e[-2] == '\\')) e--;
			if (e == p) die("%s isn't defined as anything", d->name);
			d->text = copy(p, e - p);
			for (Def *o = subst; o; o = o->next) if (!strcmp(o->name, d->name)) die("%s is already defined", d->name);
			d->next = subst;
			subst = d;
		}
		adv(eol(p) - p + (*eol(p) != 0));
	}
	adv(eol(p) - p + (*eol(p) != 0));
}

static void readrules(void) {
	bool shared = false;     // whether the last action was |
	while (*p && strncmp(p, "%%", 2)) {
		if (isblankline()) { adv(eol(p) - p + (*eol(p) != 0)); continue; }
		// C before the first rule starts yylex. POSIX has no meaning for it after that; as a comment it does no harm
		Buf *b = nrule == 1 ? &locals : &acts;
		if (!strncmp(p, "%{", 2)) { copyblock(b); continue; }
		if (*p == ' ' || *p == '\t') {
			addline(b, line, file);
			copyc(b);
			continue;
		}
		pattern();
		addf(&acts, "\tcase %d:\n", nrule - 1);
		p += strspn(p, " \t");
		char *s = p + 1 + strspn(p + (*p != 0), " \t\r");
		if (*p == '|' && (*s == '\n' || !*s)) {
			shared = true;
			adv(s - p + (*s != 0));
			continue;
		}
		shared = false;
		addline(&acts, line, file);
		copyc(&acts);
		adds(&acts, "\tbreak;\n");
	}
	if (shared) die("there's no rule after the last |");
	if (*p) {
		adv(eol(p) - p + (*eol(p) != 0));
		addline(&rest, line, file);
		adds(&rest, p);
		if (strstr(p, "REJECT")) reject = true;
		if (rest.s[rest.n - 1] != '\n') adds(&rest, "\n");
	}
}

// ---- the NFA. Each part is made with what comes after it known

enum { SPLIT = -1, ACCEPT = -2, MARK = -3 };   // MARK is between a pattern & its tail
typedef struct { int set, a, b; } Nfa;         // set is one of the above, or a set. a: where to, or the rule
static Nfa *nfa;
static int nnfa, cnfa;

static int state(int set, int a, int b) {
	nfa = more(nfa, nnfa, &cnfa, sizeof *nfa);
	nfa[nnfa] = (Nfa){ set, a, b };
	return nnfa++;
}

static int build(Re *r, int next) {
	int s, x = next;
	switch (r->op) {
	case SET: return state(r->a, next, 0);
	case CAT: return build(r->l, build(r->r, next));
	case ALT: s = build(r->l, next); return state(SPLIT, s, build(r->r, next));
	case OPT: return state(SPLIT, build(r->l, next), next);
	case STAR:
		s = state(SPLIT, next, next);
		x = build(r->l, s);
		nfa[s].a = x;
		return s;
	case PLUS:
		s = state(SPLIT, next, next);
		x = build(r->l, s);
		nfa[s].a = x;
		return x;
	case REP:
		if (r->b < 0) {
			Re star = { .op = STAR, .l = r->l };
			x = build(&star, next);
		}
		for (int i = r->a; i < r->b; i++) x = state(SPLIT, build(r->l, x), next);
		for (int i = 0; i < r->a; i++) x = build(r->l, x);
		return x;
	}
	return next;
}

// ---- the DFA

typedef struct Dfa { struct Dfa *next; int id, n, *in, *to, rule; } Dfa;
static Dfa **dfa;            // from 1, as 0 is for no match
static int ndfa = 1, cdfa;
static int class[256], nclass;

// Characters that are in all the same sets are one class
static void classes(void) {
	nclass = 1;
	for (int i = 0; i < nset; i++) {
		int to[512];
		memset(to, -1, sizeof to);
		int n = 0;
		for (int c = 0; c < 256; c++) {
			int *t = &to[class[c] * 2 + sets[i].in[c]];
			if (*t < 0) *t = n++;
			class[c] = *t;
		}
		nclass = n;
	}
}

static int *seen, *todo, *found, stamp, nfound;

// Adds NFA state s & those it leads to without reading
static void reach(int s) {
	int n = 0;
	if (seen[s] == stamp) return;
	seen[s] = stamp;
	todo[n++] = s;
	while (n) {
		Nfa *f = &nfa[s = todo[--n]];
		if (f->set != SPLIT) found[nfound++] = s;
		if (f->set == MARK) {
			if (seen[f->b] != stamp) { seen[f->b] = stamp; todo[n++] = f->b; }
		} else if (f->set == SPLIT) {
			if (seen[f->b] != stamp) { seen[f->b] = stamp; todo[n++] = f->b; }
			if (seen[f->a] != stamp) { seen[f->a] = stamp; todo[n++] = f->a; }
		}
	}
}

static int cmpint(const void *a, const void *b) {
	int x = *(const int *)a, y = *(const int *)b;
	return (x > y) - (x < y);
}

// The DFA state for what was found
static int dstate(void) {
	static Dfa *table[4096];
	int rule = 0, n = 0;
	for (int i = 0; i < nfound; i++) {
		Nfa *f = &nfa[found[i]];
		if (f->set == ACCEPT && (!rule || f->a < rule)) rule = f->a;
	}
	// without REJECT only the first rule matters
	for (int i = 0; i < nfound; i++)
		if (reject || nfa[found[i]].set != ACCEPT || nfa[found[i]].a == rule) found[n++] = found[i];
	qsort(found, n, sizeof *found, cmpint);
	unsigned h = 0;
	for (int i = 0; i < n; i++) h = h * 31 + found[i];
	Dfa **d = &table[(h ^ h >> 12) & 4095];
	for (; *d; d = &(*d)->next)
		if ((*d)->n == n && !memcmp((*d)->in, found, n * sizeof *found)) return (*d)->id;
	*d = get(1, sizeof **d);
	(*d)->n = n;
	(*d)->in = get(n, sizeof *found);
	memcpy((*d)->in, found, n * sizeof *found);
	(*d)->to = get(nclass, sizeof(int));
	(*d)->rule = rule;
	(*d)->id = ndfa;
	dfa = more(dfa, ndfa, &cdfa, sizeof *dfa);
	dfa[ndfa] = *d;
	return ndfa++;
}

static int *startstate;

static void makedfa(void) {
	int *entry = get(nrule, sizeof *entry), rep[256];
	for (int i = 1; i < nrule; i++) {
		Rule *r = &rules[i];
		int end = state(ACCEPT, i, 0);
		if (r->tail) {
			end = build(r->tail, end);
			if (r->trail == INT_MAX) end = state(MARK, i, end);
		}
		entry[i] = build(r->re, end);
	}
	classes();
	for (int c = 255; c >= 0; c--) rep[class[c]] = c;
	seen = get(nnfa, sizeof *seen);
	todo = get(nnfa, sizeof *todo);
	found = get(nnfa, sizeof *found);
	startstate = get(ncond * 2, sizeof *startstate);
	for (int i = 0; i < ncond * 2; i++) {
		stamp++;
		nfound = 0;
		for (int j = 1; j < nrule; j++)
			if (rules[j].in[i / 2] && (i & 1 || !rules[j].bol)) reach(entry[j]);
		startstate[i] = dstate();
	}
	for (int i = 1; i < ndfa; i++) {
		Dfa *d = dfa[i];
		for (int c = 0; c < nclass; c++) {
			stamp++;
			nfound = 0;
			for (int j = 0; j < d->n; j++) {
				Nfa *f = &nfa[d->in[j]];
				if (f->set >= 0 && sets[f->set].in[rep[c]]) reach(f->a);
			}
			if (nfound) d->to[c] = dstate();
		}
	}
	// what's matched is never empty, so a rule counts where something leads to it
	for (int i = 1; i < ndfa; i++)
		for (int c = 0; c < nclass; c++) {
			Dfa *d = dfa[dfa[i]->to[c] ? dfa[i]->to[c] : i];
			if (!dfa[i]->to[c]) continue;
			rules[d->rule].used = true;
			if (reject) for (int j = 0; j < d->n; j++) if (nfa[d->in[j]].set == ACCEPT) rules[nfa[d->in[j]].a].used = true;
		}
	const char *was = file;
	int wasline = line;
	for (int i = 1; i < nrule; i++)
		if (!rules[i].used) { file = rules[i].file; line = rules[i].line; warn("this rule is never matched"); }
	file = was;
	line = wasline;
	free(entry);
}

// ---- the tables

static int *base, *other, *to, *check, cto, ccheck, ntable, nmove;

// Each state lists its moves that differ from those of another one, which is then looked at for the rest
static void pack(void) {
	int *deep = get(ndfa, sizeof *deep), *cols = get(nclass, sizeof *cols), low = 0;
	base = get(ndfa, sizeof *base);
	other = get(ndfa, sizeof *other);
	for (int i = 1; i < ndfa; i++) {
		int *a = dfa[i]->to, best = 0, n = 0;
		for (int c = 0; c < nclass; c++) best += a[c] != 0;
		nmove += best;
		if (!best) { base[i] = -1; continue; }
		// the last few & the first few are the likeliest to be alike
		for (int j = i - 1; j > 0 && best; j--) {
			if (i - j > 500 && j > 500) j = 500;
			if (base[j] < 0 || deep[j] > 3) continue;
			int k = 0, *b = dfa[j]->to;
			for (int c = 0; c < nclass && k < best; c++) k += a[c] != b[c];
			if (k < best) { best = k; other[i] = j; }
		}
		if (other[i]) deep[i] = deep[other[i]] + 1;
		for (int c = 0; c < nclass; c++)
			if (a[c] != (other[i] ? dfa[other[i]]->to[c] : 0)) cols[n++] = c;
		if (!n) continue;
		while (low < ntable && check[low]) low++;
		for (int at = low > cols[0] ? low - cols[0] : 0;; at++) {
			int k = 0;
			while (k < n && (at + cols[k] >= ntable || !check[at + cols[k]])) k++;
			if (k < n) continue;
			base[i] = at;
			break;
		}
		// the last base can have any class added to it
		while (ntable < base[i] + nclass) {
			to = more(to, ntable, &cto, sizeof *to);
			check = more(check, ntable, &ccheck, sizeof *check);
			to[ntable] = check[ntable] = 0;
			ntable++;
		}
		for (int k = 0; k < n; k++) { to[base[i] + cols[k]] = a[cols[k]]; check[base[i] + cols[k]] = i; }
	}
	if (!ntable) {
		to = get(nclass, sizeof *to);
		check = get(nclass, sizeof *check);
		ntable = nclass;
	}
	free(deep); free(cols);
}

// ---- the scanner

static const char *const top[] = {
	"#include <stdio.h>",
	"#include <stdlib.h>",
	"#include <string.h>",
	"#define BEGIN yycond =",
	"#define REJECT do { yyagain = 1; goto yyrejected; } while (0)",
	"FILE *yyin, *yyout;",
	"int yyleng;",
	"static int yycond, yyagain, yymoring;",
	"int yylex(void);",
	"static int yymore(void);",
	"static int yyless(int);",
	"static int input(void);",
	"static int unput(int);",
	NULL
};

static const char *const body[] = {
	"#ifndef ECHO",
	"#define ECHO fwrite(yytext, 1, yyleng, yyout)",
	"#endif",
	"#ifndef yywrap",
	"int yywrap(void);",
	"#endif",
	"",
	"/* What's read: yybuf has yyend characters, & those from yypos are still to be matched. The one before yytok,",
	"   where the last match starts, is kept to know whether a line starts there */",
	"static char *yybuf;",
	"static int yysize, yyend, yypos, yytok, yyeof, yykeep;",
	"",
	"static void yyfail(const char *yywhy)",
	"{",
	"	fprintf(stderr, \"lex: %s\\n\", yywhy);",
	"	exit(1);",
	"}",
	"static void *yyroom(void *yyp, size_t yyn)",
	"{",
	"	if (!(yyp = realloc(yyp, yyn))) yyfail(\"out of memory\");",
	"	return yyp;",
	"}",
	"static void yyinit(void)",
	"{",
	"	if (!yyin) yyin = stdin;",
	"	if (!yyout) yyout = stdout;",
	"	if (yybuf) return;",
	"	yybuf = yyroom(NULL, yysize = 4096);",
	"	yybuf[0] = '\\n';",
	"	yyend = yypos = yytok = 1;",
	"}",
	"/* As in flex, a scanner can define this to get its text from elsewhere: yyn is how much it got, 0 at the end */",
	"#ifndef YY_INPUT",
	"#define YY_INPUT(yyp, yyn, yymax) yyn = yyread(yyp, yymax)",
	"/* Reads up to the end of a line, so that one typed is seen at once */",
	"static int yyread(char *yyp, int yymax)",
	"{",
	"	int yyc, yyn = 0;",
	"	while (yyn < yymax) {",
	"		if ((yyc = getc(yyin)) == EOF) {",
	"			if (ferror(yyin)) yyfail(\"can't read the input\");",
	"			yyeof = 1;",
	"			break;",
	"		}",
	"		yyp[yyn++] = yyc;",
	"		if (yyc == '\\n') break;",
	"	}",
	"	return yyn;",
	"}",
	"#endif",
	"/* Gives 0 at the end of the file */",
	"static int yyfill(void)",
	"{",
	"	int yyn = yytok - 1;",
	"	if (yyeof) return 0;",
	"	if (yyn > 0) {",
	"		memmove(yybuf, yybuf + yyn, yyend - yyn);",
	"		yyend -= yyn;",
	"		yypos -= yyn;",
	"		yytok = 1;",
	"	}",
	"	if (yysize - yyend < 1024) yybuf = yyroom(yybuf, yysize *= 2);",
	"	YY_INPUT(yybuf + yyend, yyn, yysize - yyend);",
	"	if (yyn <= 0) return 0;",
	"	yyend += yyn;",
	"	return 1;",
	"}",
	"static int input(void)",
	"{",
	"	yyinit();",
	"	if (yypos == yyend && !yyfill()) return 0;",
	"	return (unsigned char)yybuf[yypos++];",
	"}",
	"static int unput(int yyc)",
	"{",
	"	yyinit();",
	"	if (yypos <= 1) {",
	"		int yyn = yysize;",
	"		yybuf = yyroom(yybuf, yysize *= 2);",
	"		memmove(yybuf + yyn, yybuf, yyend);",
	"		memset(yybuf, 0, yyn);",
	"		yyend += yyn;",
	"		yypos += yyn;",
	"		yytok += yyn;",
	"	}",
	"	yybuf[--yypos] = yyc;",
	"	if (yytok > yypos) yytok = yypos;",
	"	return yyc;",
	"}",
	"static int yymore(void)",
	"{",
	"	return yymoring = 1;",
	"}",
	"static int yyless(int yyn)",
	"{",
	"	if (yyn < 0) yyn = 0;",
	"	while (yyleng > yyn) unput((unsigned char)yytext[--yyleng]);",
	"	yytext[yyleng] = 0;",
	"	return 0;",
	"}",
	"/* Makes the next yyn characters yytext, after what yymore kept of the last */",
	"static void yytake(int yyn)",
	"{",
	"#ifdef YYARRAY",
	"	if (yykeep + yyn >= YYLMAX) yyfail(\"a match is longer than YYLMAX\");",
	"#else",
	"	static int yymax;",
	"	if (yykeep + yyn >= yymax) yytext = yyroom(yytext, yymax = (yykeep + yyn) * 2 + 64);",
	"#endif",
	"	memcpy(yytext + yykeep, yybuf + yytok, yyn);",
	"	yyleng = yykeep + yyn;",
	"	yytext[yyleng] = 0;",
	"	yypos = yytok + yyn;",
	"}",
	NULL
};

// With REJECT, or a tail whose start has to be looked for, all states gone through are kept, & each has a list:
// the rules that match there, & as -rule those whose tail can start there
static const char *const pick[] = {
	"static int *yypast, yypastmax, yylen, yynth;",
	"",
	"/* The next rule that matches, the longest first. 0 when there's none left */",
	"static int yypick(void)",
	"{",
	"	while (yylen > 0) {",
	"		int yys = yypast[yylen];",
	"		while (yylist[yys] + yynth < yylist[yys + 1]) {",
	"			int yyr = yyrules[yylist[yys] + yynth++];",
	"			if (yyr > 0) return yyr;",
	"		}",
	"		yylen--;",
	"		yynth = 0;",
	"	}",
	"	return 0;",
	"}",
	NULL
};

static const char *const match1[] = {
	"/* Finds the next match & gives its rule: 0 when no rule matches a character, -1 at the end */",
	"static int yymatch(void)",
	"{",
	"	int yys, yyi = 0, yyc, yyn, yyrule, yylast;",
	"	yyinit();",
	NULL
};
static const char *const matchreject[] = {
	"	if (yyagain) {",
	"		yyagain = yymoring = 0;",
	"		yyrule = yypick();",
	"		yylast = yylen;",
	"		goto yyfound;",
	"	}",
	NULL
};
static const char *const match2[] = {
	"	yykeep = yymoring ? yyleng : 0;",
	"	yymoring = 0;",
	"	yytok = yypos;",
	"	while (yypos == yyend && !yyfill()) {",
	"		yyeof = 0;",
	"		if (yywrap()) {",
	"			yykeep = 0;",
	"			yytake(0);",
	"			return -1;",
	"		}",
	"		if (!yykeep) yybuf[yypos - 1] = '\\n';",
	"	}",
	"	yys = yystart[yycond * 2 + (yybuf[yytok - 1] == '\\n')];",
	"	yyn = yyrule = yylast = 0;",
	"	for (;;) {",
	NULL
};
static const char *const matchkeep[] = {
	"		if (yyn >= yypastmax) yypast = yyroom(yypast, (yypastmax = yyn * 2 + 64) * sizeof *yypast);",
	"		yypast[yyn] = yys;",
	NULL
};
static const char *const match3[] = {
	"		if (yybase[yys] < 0) break;",
	"		if (yytok + yyn == yyend && !yyfill()) break;",
	"		yyc = yyclass[(unsigned char)yybuf[yytok + yyn]];",
	"		while (yys && yycheck[yyi = yybase[yys] + yyc] != yys) yys = yyother[yys];",
	"		if (!yys || !(yys = yyto[yyi])) break;",
	"		yyn++;",
	NULL
};
static const char *const matchend[] = {
	"	}",
	"	yylen = yyn;",
	"	yynth = 0;",
	"	yyrule = yypick();",
	"	yylast = yylen;",
	NULL
};
static const char *const matchend1[] = {
	"		if (yyrule1[yys]) {",
	"			yyrule = yyrule1[yys];",
	"			yylast = yyn;",
	"		}",
	"	}",
	NULL
};
static const char *const match4[] = {
	"	if (!yyrule) yylast = 1;",
	NULL
};
static const char *const matchtail[] = {
	"	yyn = yytail[yyrule];",
	"	if (yyn > 0 && yyn != YYFIND) yylast -= yyn;",
	"	if (yyn < 0) yylast = -yyn - 1;",
	NULL
};
static const char *const matchfind[] = {
	"	if (yyn == YYFIND)",
	"		for (; yylast > 0; yylast--) {",
	"			yyi = yylist[yypast[yylast]];",
	"			while (yyi < yylist[yypast[yylast] + 1] && yyrules[yyi] != -yyrule) yyi++;",
	"			if (yyi < yylist[yypast[yylast] + 1]) break;",
	"		}",
	NULL
};

static void addlines(Buf *b, const char *const *l) {
	for (; *l; l++) { adds(b, *l); adds(b, "\n"); }
}

static void scanner(Buf *b) {
	static const char self[] = "lex.yy.c";
	bool keep = reject || vartail;
	adds(b, "/* Made by lex */\n");
	addlines(b, top);
	if (isarray) adds(b, "#define YYARRAY 1\n#ifndef YYLMAX\n#define YYLMAX 8192\n#endif\nchar yytext[YYLMAX];\n");
	else adds(b, "char *yytext;\n");
	addbuf(b, &defs);
	addline(b, b->lines + 2, self);
	for (int i = 0; i < ncond; i++) addf(b, "#define %s %d\n", conds[i].name, i);
	addlines(b, body);

	int *v = get(ndfa + 256 + nrule, sizeof *v);
	array(b, "yyclass", class, 256);
	array(b, "yystart", startstate, ncond * 2);
	array(b, "yybase", base, ndfa);
	array(b, "yyother", other, ndfa);
	array(b, "yyto", to, ntable);
	array(b, "yycheck", check, ntable);
	if (keep) {
		int *list = NULL, n = 0, cap = 0;
		for (int i = 1; i < ndfa; i++) {
			v[i] = n;
			int from = n;
			for (int j = 0; j < dfa[i]->n; j++) {
				Nfa *f = &nfa[dfa[i]->in[j]];
				if (f->set != ACCEPT && f->set != MARK) continue;
				list = more(list, n, &cap, sizeof *list);
				list[n++] = f->set == MARK ? -f->a : f->a;
			}
			if (n - from > 1) qsort(list + from, n - from, sizeof *list, cmpint);
		}
		v[ndfa] = n;
		array(b, "yylist", v, ndfa + 1);
		array(b, "yyrules", list, n);
		addlines(b, pick);
		free(list);
	} else {
		for (int i = 1; i < ndfa; i++) v[i] = dfa[i]->rule;
		array(b, "yyrule1", v, ndfa);
	}
	if (anytail) {
		int find = 1;
		v[0] = 0;
		for (int i = 1; i < nrule; i++) if (rules[i].trail != INT_MAX && rules[i].trail >= find) find = rules[i].trail + 1;
		for (int i = 1; i < nrule; i++) v[i] = rules[i].trail == INT_MAX ? find : rules[i].trail;
		addf(b, "#define YYFIND %d\n", find);
		array(b, "yytail", v, nrule);
	}
	free(v);
	addlines(b, match1);
	if (reject) addlines(b, matchreject);
	addlines(b, match2);
	if (keep) addlines(b, matchkeep);
	addlines(b, match3);
	addlines(b, keep ? matchend : matchend1);
	if (reject) adds(b, "yyfound:\n");
	addlines(b, match4);
	if (anytail) addlines(b, matchtail);
	if (vartail) addlines(b, matchfind);
	adds(b, "	yytake(yylast);\n	return yyrule;\n}\n\nint yylex(void)\n{\n");
	if (locals.n) { addbuf(b, &locals); addline(b, b->lines + 2, self); }
	adds(b, "	for (;;) {\n");
	if (reject) adds(b, "yyrejected:\n");
	adds(b, "	switch (yymatch()) {\n	case -1: return 0;\n	case 0: ECHO; break;\n");
	addbuf(b, &acts);
	addline(b, b->lines + 2, self);
	adds(b, "	}\n	}\n}\n");
	addbuf(b, &rest);
}

static _Noreturn void usage(void) {
	fprintf(stderr, "usage: lex [-t] [-n|-v] [file..]\n");
	exit(2);
}

int main(int argc, char **argv) {
	tool = "lex";
	names = get(argc + 1, sizeof *names);
	starts = get(argc + 1, sizeof *starts);
	for (int c; (c = option(argc, argv, "ntv")) != -1;) switch (c) {
	case 0: names[nfile++] = optarg; break;
	case 'n': quiet = true; break;
	case 't': tostdout = true; break;
	case 'v': stats = true; break;
	default: usage();
	}
	if (!nfile) names[nfile++] = "-";
	adds(&src, "");
	for (int i = 0; i < nfile; i++) {
		// a file's last line may have no end
		if (src.n && src.s[src.n - 1] != '\n') adds(&src, "\n");
		starts[i] = src.n;
		addfile(&src, names[i]);
		if (!strcmp(names[i], "-")) names[i] = "stdin";
	}
	p = src.s;
	file = names[0];
	line = 1;
	at();
	definitions();
	readrules();
	makedfa();
	pack();
	file = NULL;
	Buf out = {0};
	scanner(&out);
	writefile(&out, tostdout ? NULL : "lex.yy.c");
	if (stats && !quiet) {
		int nre = 0;
		for (int i = 0; i < nnfa; i++) nre += nfa[i].set >= 0;
		fprintf(tostdout ? stderr : stdout, "%d rules, %d start conditions\n%d positions (%%p)\n%d states (%%n)\n"
			"%d transitions (%%a)\n%d parse tree nodes (%%e)\n%d character classes (%%k)\n%d output entries (%%o)\n"
			"Tables grow as needed, so %%p, %%n, %%a, %%e, %%k & %%o change nothing\n",
			nrule - 1, ncond, nre, ndfa - 1, nmove, nnfa, nclass, ntable);
		if (fflush(stdout)) die("write error");
	}
	return 0;
}
