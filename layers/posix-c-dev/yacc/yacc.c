// yacc [-dltv] [-b file_prefix] [-p sym_prefix] grammar
// Makes a parser in C from a grammar: y.tab.c, with -d y.tab.h, & with -v y.output, which says what its states are.
// Tables are LALR(1), by the method of DeRemer & Pennello. All of yacc's own tables grow, so there are no limits.
// Past POSIX: %expect N, for a grammar with N shift/reduce conflicts, & a token numbered 0 names the end of input
#include "../gen.h"

typedef struct Sym {
	struct Sym *next;
	char *name, *tag;
	int num, idx;        // what yylex gives for it, & its place in the tables
	int prec, assoc;     // assoc is l, r or n, 0 for none
	bool token, lit, seen, isleft;
	int line;
} Sym;

typedef struct { Sym *left, *prec; Sym **right; int n, line; char *act; int actline; bool used; } Rule;

static char *p;              // where we are in the grammar
static char *prefix = "yy", *base = "y";
static bool nolines, report, debug, typed;
static Sym *syms, **lastsym = &syms, *endsym, *errsym, *start;
static Rule *rules;
static int nrule, crule;
static Buf code[2], unionbody;  // C from before & after %union
static int unionline, expected = -1;
static int nt, nsym, nstate, nsr, nrr;

static _Noreturn void usage(void) {
	fprintf(stderr, "usage: yacc [-dltv] [-b file_prefix] [-p sym_prefix] grammar\n");
	exit(2);
}

// ---- reading the grammar

static void adv(int n) {
	while (n--) if (*p++ == '\n') line++;
}
static void skip(void) {
	for (;;) {
		if (*p && strchr(" \t\r\n\f\v", *p)) adv(1);
		else if (*p == '/' && (p[1] == '*' || p[1] == '/')) adv(quoted(p));
		else return;
	}
}
static bool namestart(int c) { return idstart(c) || c == '.'; }

static char *name(void) {
	int n = 0;
	if (namestart(*p)) while (idchar(p[n]) || p[n] == '.') n++;
	if (!n) return NULL;
	p += n;
	return copy(p - n, n);
}

static Sym *find(const char *name) {
	Sym *s = syms;
	while (s && strcmp(s->name, name)) s = s->next;
	if (s) return s;
	s = get(1, sizeof *s);
	s->name = copy(name, strlen(name));
	s->line = line;
	*lastsym = s;
	lastsym = &s->next;
	return s;
}

// The name or literal here, or NULL
static Sym *symbol(void) {
	skip();
	if (*p != '\'') {
		char *s = name();
		return s ? find(s) : NULL;
	}
	char *s = p + 1, text[8];
	if (*s == '\'' || *s == '\n' || !*s) die("this literal is empty");
	int c = (unsigned char)*s++;
	if (c == '\\') {
		if (!*s || *s == '\n') die("this literal has no end");
		c = escape(&s);
	}
	if (*s != '\'') die("a literal is one character");
	if (!c) die("a literal can't be NUL");
	p = s + 1;
	static const char esc[] = "\a\b\f\n\r\t\v\\'";
	char *e = strchr(esc, c);
	if (e) snprintf(text, sizeof text, "'\\%c'", "abfnrtv\\'"[e - esc]);
	else snprintf(text, sizeof text, c < 32 || c > 126 ? "'\\%03o'" : "'%c'", c);
	Sym *y = find(text);
	if (!y->lit) { y->lit = y->token = true; y->num = c; }
	return y;
}

static char *tag(void) {
	skip();
	if (*p != '<') return NULL;
	p++;
	int n = strcspn(p, ">\n");
	if (p[n] != '>' || !n) die("this tag has no >");
	p += n + 1;
	typed = true;
	return copy(p - n - 1, n);
}

static int number(void) {
	long v = 0;
	for (; isdigit((unsigned char)*p); p++)
		if ((v = v * 10 + *p - '0') > 1000000) die("this number is too large");
	return v;
}

// %token, %left, %right, %nonassoc & %type, the last with type set
static void declare(bool type, int assoc) {
	static int prec;
	char *t = tag();
	int count = 0;
	Sym *s;
	if (type && !t) die("%%type needs a <tag>");
	if (assoc) prec++;
	for (; (s = symbol()); count++) {
		if (t) {
			if (s->tag && strcmp(s->tag, t)) die("%s already has the type <%s>", s->name, s->tag);
			s->tag = t;
		}
		skip();
		if (type) {
			if (s->lit) die("%%type can't have a literal");
			if (isdigit((unsigned char)*p)) die("%%type can't have a number");
			continue;
		}
		if (assoc) {
			if (s->assoc) die("%s already has a precedence", s->name);
			s->assoc = assoc;
			s->prec = prec;
		}
		s->token = true;
		if (isdigit((unsigned char)*p)) {
			int n = number();
			if (s->seen && n != s->num) die("%s already has a number", s->name);
			if (!n && s != endsym) {
				if (!s->next && !s->lit && s != errsym && endsym->name[0] == '$') {
					// it's the end's name then. It's the newest, so the last one in the list
					Sym *q = syms;
					while (q->next != s) q = q->next;
					q->next = NULL;
					lastsym = &q->next;
					endsym->name = s->name;
					endsym->tag = s->tag;
					endsym->prec = s->prec;
					endsym->assoc = s->assoc;
					s = endsym;
				} else die("%s can't be 0", s->name);
			}
			s->num = n;
		}
		s->seen = true;
	}
	if (!count) die("a name was expected");
}

static void braces(Buf *b) {
	int depth = 0, at = line;
	do {
		int n = quoted(p);
		if (!n) { depth += brace(p); n = 1; }
		if (!*p) { line = at; die("this { has no }"); }
		addn(b, p, n);
		adv(n);
	} while (depth);
}

static void declarations(void) {
	for (;;) {
		skip();
		if (*p == ';') { p++; continue; }
		if (!*p) die("there's no %%%%");
		if (*p++ != '%') die("a declaration was expected");
		if (*p == '%') { p++; return; }
		if (*p == '{') {
			Buf *b = &code[unionline > 0];
			int at = line;
			p++;
			if (!nolines) addline(b, line, file);
			while (*p != '%' || p[1] != '}') {
				if (!*p) { line = at; die("this %%{ has no %%}"); }
				int n = quoted(p);
				if (!n) n = 1;
				addn(b, p, n);
				adv(n);
			}
			p += 2;
			adds(b, "\n");
			continue;
		}
		char *w = name();
		if (!w) die("a declaration was expected");
		if (!strcmp(w, "token")) declare(false, 0);
		else if (!strcmp(w, "left")) declare(false, 'l');
		else if (!strcmp(w, "right")) declare(false, 'r');
		else if (!strcmp(w, "nonassoc")) declare(false, 'n');
		else if (!strcmp(w, "type")) declare(true, 0);
		else if (!strcmp(w, "start")) {
			Sym *s = symbol();
			if (!s) die("a name was expected");
			if (start && start != s) die("there's more than one %%start");
			start = s;
		} else if (!strcmp(w, "union")) {
			skip();
			if (unionline) die("there's more than one %%union");
			if (*p != '{') die("%%union needs a {");
			unionline = line;
			typed = true;
			braces(&unionbody);
		} else if (!strcmp(w, "expect")) {
			skip();
			if (!isdigit((unsigned char)*p)) die("%%expect needs a number");
			expected = number();
		} else die("there's no %%%s", w);
	}
}

static Sym **body;       // the rule being read
static int nbody, cbody;

static int addrule(Sym *left, Sym **right, int n, int at) {
	rules = more(rules, nrule, &crule, sizeof *rules);
	Rule *r = &rules[nrule];
	*r = (Rule){ .left = left, .n = n, .line = at };
	r->right = get(n, sizeof *r->right);
	if (n) memcpy(r->right, right, n * sizeof *right);
	for (int i = 0; i < n; i++) if (right[i]->token) r->prec = right[i];
	return nrule++;
}

typedef struct { char *s; int len, line, n; } Act;  // n: how many symbols are before it

// Puts an action's C in rule r, with its $ replaced. left has the type of $$
static void action(int r, Act *a, Sym *left) {
	Buf b = {0};
	int now = line;
	char *s = a->s, *end = s + a->len;
	line = a->line;
	while (s < end) {
		int n = quoted(s);
		if (n || *s != '$') {
			if (!n) n = 1;
			for (int i = 0; i < n; i++) if (s[i] == '\n') line++;
			addn(&b, s, n);
			s += n;
			continue;
		}
		char *t = NULL, *from = s++;
		if (*s == '<') {
			n = strcspn(s, ">\n");
			if (s[n] != '>' || n == 1) die("this tag has no >");
			t = copy(s + 1, n - 1);
			s += n + 1;
		}
		bool neg = *s == '-' && isdigit((unsigned char)s[1]);
		if (*s == '$') {
			s++;
			if (!t && left) t = left->tag;
			adds(&b, "(yyval");
		} else if (neg || isdigit((unsigned char)*s)) {
			long v = strtol(s, &s, 10);
			if (v > a->n || v < -10000) die("$%ld isn't before this action", v);
			if (!t && v > 0) t = body[v - 1]->tag;
			addf(&b, "(yyvsp[%ld]", v - a->n);
		} else {
			addn(&b, from, 1);
			s = from + 1;
			continue;
		}
		if (t) addf(&b, ".%s", t);
		else if (typed) die("%.*s has no type", (int)(s - from), from);
		adds(&b, ")");
	}
	line = now;
	rules[r].act = b.s;
	rules[r].actline = a->line;
}

static void grammar(void) {
	Sym *left = NULL;
	addrule(find("$accept"), NULL, 0, line);   // filled in when the start is known
	for (;;) {
		skip();
		if (!*p || (*p == '%' && p[1] == '%')) break;
		if (*p == ';') { p++; continue; }
		if (*p == '|') {
			if (!left) die("there's no rule before this |");
			p++;
		} else {
			if (*p == '\'' || !(left = symbol())) die("a rule was expected");
			if (left->token) die("%s is a token, so it can't have rules", left->name);
			skip();
			if (*p++ != ':') die("a : was expected after %s", left->name);
			if (!start) start = left;
			left->isleft = true;
		}
		Act act = {0};
		Sym *prec = NULL, *s;
		int at = line;
		nbody = 0;
		for (;;) {
			skip();
			bool isact = *p == '{', isname = *p == '\'' || namestart(*p);
			if (isname) {
				// a name with a : after it starts the next rule
				char *was = p;
				int wasline = line;
				if (*p != '\'') {
					free(name());
					skip();
					if (*p == ':') isname = false;
					p = was;
					line = wasline;
				}
			}
			if (*p == '%' && p[1] != '%') {
				p++;
				char *w = name();
				if (!w || strcmp(w, "prec")) die("only %%prec can be in a rule");
				if (prec) die("this rule has more than one %%prec");
				if (!(prec = symbol())) die("%%prec needs a token");
				if (!prec->token) die("%s isn't a token", prec->name);
				continue;
			}
			if (!isact && !isname) break;
			if (prec && isname) die("%%prec goes after the rule's symbols");
			if (act.s) {
				// it's not the last, so it's an empty rule of its own
				char t[24];
				snprintf(t, sizeof t, "$$%d", nrule);
				s = find(t);
				s->isleft = true;
				action(addrule(s, NULL, 0, act.line), &act, NULL);
				body = more(body, nbody, &cbody, sizeof *body);
				body[nbody++] = s;
				act.s = NULL;
			}
			if (isname) {
				s = symbol();
				body = more(body, nbody, &cbody, sizeof *body);
				body[nbody++] = s;
			} else {
				Buf skipped = {0};
				act = (Act){ p, 0, line, nbody };
				braces(&skipped);
				act.len = skipped.n;
				free(skipped.s);
			}
		}
		if (*p && *p != '|' && *p != ';' && *p != '%' && !namestart(*p)) die("%c can't be in a rule", *p);
		int r = addrule(left, body, nbody, at);
		if (prec) rules[r].prec = prec;
		if (act.s) action(r, &act, left);
		else if (left->tag && !nbody) warn("this empty rule gives %s no value", left->name);
		else if (left->tag && (!body[0]->tag || strcmp(body[0]->tag, left->tag)))
			warn("%s is <%s>, but the value it gets is that of %s, which is%s%s%s", left->name, left->tag, body[0]->name,
				body[0]->tag ? " <" : "n't typed", body[0]->tag ? body[0]->tag : "", body[0]->tag ? ">" : "");
	}
	if (nrule == 1) die("there are no rules");
	if (!start->isleft) die("%s is the start, but has no rules", start->name);
	Sym *first[] = { start, endsym };
	rules[0].n = 2;
	rules[0].right = get(2, sizeof *first);
	memcpy(rules[0].right, first, sizeof first);
}

static Sym **bynum;    // tokens by what yylex gives
static int maxnum = 256;
static Sym **byidx;

static void numbers(void) {
	bool bad = false;
	rules[0].left->isleft = true;
	for (Sym *s = syms; s; s = s->next) {
		if (!s->token && !s->isleft) {
			line = s->line;
			warn("%s isn't a token & has no rules", s->name);
			bad = true;
		}
		if (s->num > maxnum) maxnum = s->num;
		if (s->token) nt++;
		nsym++;
	}
	if (bad) { file = NULL; die("there are names with no meaning"); }
	nt++;      // for what isn't a token
	nsym++;
	bynum = get(maxnum + nt + 1, sizeof *bynum);
	byidx = get(nsym, sizeof *byidx);
	static Sym undef = { .name = "$undefined", .idx = 2, .token = true };
	byidx[2] = &undef;
	int t = 3, n = nt, next = 257;
	for (Sym *s = syms; s; s = s->next) {
		if (s->token && (s->num || s == endsym)) {
			if (bynum[s->num]) { line = s->line; die("%s & %s are both %d", bynum[s->num]->name, s->name, s->num); }
			bynum[s->num] = s;
		}
		s->idx = s == endsym ? 0 : s == errsym ? 1 : s->token ? t++ : n++;
		byidx[s->idx] = s;
	}
	for (Sym *s = syms; s; s = s->next)
		if (s->token && !s->num && s != endsym) {
			while (bynum[next]) next++;
			bynum[s->num = next] = s;
			if (next > maxnum) maxnum = next;
		}
}

// ---- the states

// Sets of bits
static int words;
static bool has(const unsigned *s, int i) { return s[i / 32] >> i % 32 & 1; }
static void put(unsigned *s, int i) { s[i / 32] |= 1u << i % 32; }
static bool join(unsigned *a, const unsigned *b, int n) {
	unsigned d = 0;
	for (int i = 0; i < n; i++) { d |= b[i] & ~a[i]; a[i] |= b[i]; }
	return d;
}

// An item is a place in all the right sides after each other. At the end of rule r's is -r - 1
static int *item, *first, nitem;
static bool *nullable, *tailnull;   // by symbol; by item, for all that's left of the rule
static int *leftrules, *leftat;     // the rules of each nonterminal, from leftat[i]
static unsigned *derive;            // the nonterminals that can be first in each
static int dwords;

typedef struct State {
	struct State *next;
	int id, *items, n;
	int *sym, *to, ntrans, nterm;   // sorted by sym, so the nterm tokens are first
	int firstgoto;
	int *red, nred;                 // rules that can end here, & what can follow them
	unsigned *look;
	int def, sr, rr;
} State;

static State **states;
static int cstate;

static void setup(void) {
	int n = nsym - nt;
	for (int r = 0; r < nrule; r++) nitem += rules[r].n + 1;
	item = get(nitem, sizeof *item);
	first = get(nrule, sizeof *first);
	nullable = get(nsym, 1);
	tailnull = get(nitem, 1);
	leftat = get(n + 1, sizeof *leftat);
	leftrules = get(nrule, sizeof *leftrules);
	dwords = (n + 31) / 32;
	derive = get((size_t)n * dwords, sizeof *derive);
	int at = 0;
	for (int r = 0; r < nrule; r++) {
		first[r] = at;
		for (int i = 0; i < rules[r].n; i++) item[at++] = rules[r].right[i]->idx;
		item[at++] = -r - 1;
		leftat[rules[r].left->idx - nt + 1]++;
	}
	for (int i = 0; i < n; i++) leftat[i + 1] += leftat[i];
	int *next = get(n, sizeof *next);
	memcpy(next, leftat, n * sizeof *next);
	for (int r = 0; r < nrule; r++) leftrules[next[rules[r].left->idx - nt]++] = r;
	free(next);
	for (bool again = true; again;) {
		again = false;
		for (int r = 0; r < nrule; r++) {
			int i = first[r], l = rules[r].left->idx;
			while (item[i] >= 0 && nullable[item[i]]) i++;
			if (item[i] < 0 && !nullable[l]) again = nullable[l] = true;
		}
	}
	for (int i = nitem - 1; i >= 0; i--) tailnull[i] = item[i] < 0 || (nullable[item[i]] && tailnull[i + 1]);
	for (int i = 0; i < n; i++) put(derive + i * dwords, i);
	for (int r = 0; r < nrule; r++)
		if (item[first[r]] >= nt) put(derive + (rules[r].left->idx - nt) * dwords, item[first[r]] - nt);
	for (int k = 0; k < n; k++)
		for (int i = 0; i < n; i++)
			if (has(derive + i * dwords, k)) join(derive + i * dwords, derive + k * dwords, dwords);
}

// All items of state s go to out, its own first
static int closure(State *s, int *out) {
	static unsigned *set;
	if (!set) set = get(dwords, sizeof *set);
	memset(set, 0, dwords * sizeof *set);
	int n = 0;
	for (int i = 0; i < s->n; i++) {
		out[n++] = s->items[i];
		int x = item[s->items[i]];
		if (x >= nt) join(set, derive + (x - nt) * dwords, dwords);
	}
	for (int i = 0; i < nsym - nt; i++)
		if (has(set, i))
			for (int j = leftat[i]; j < leftat[i + 1]; j++) out[n++] = first[leftrules[j]];
	return n;
}

static int cmpint(const void *a, const void *b) {
	int x = *(const int *)a, y = *(const int *)b;
	return (x > y) - (x < y);
}

static int state(const int *items, int n) {
	static State *table[4096];
	unsigned h = 0;
	for (int i = 0; i < n; i++) h = h * 31 + items[i];
	State **s = &table[(h ^ h >> 12) & 4095];
	for (; *s; s = &(*s)->next)
		if ((*s)->n == n && !memcmp((*s)->items, items, n * sizeof *items)) return (*s)->id;
	*s = get(1, sizeof **s);
	(*s)->items = get(n, sizeof *items);
	memcpy((*s)->items, items, n * sizeof *items);
	(*s)->n = n;
	(*s)->id = nstate;
	states = more(states, nstate, &cstate, sizeof *states);
	states[nstate] = *s;
	return nstate++;
}

static void makestates(void) {
	int *all = get(nitem, sizeof *all), *kern = get(nitem, sizeof *kern), *link = get(nitem, sizeof *link);
	int *head = get(nsym, sizeof *head);
	state(&first[0], 1);
	for (int i = 0; i < nstate; i++) {
		State *s = states[i];
		int n = closure(s, all), count = 0;
		for (int x = 0; x < nsym; x++) head[x] = -1;
		for (int j = 0; j < n; j++) {
			int x = item[all[j]];
			if (x < 0) { if (x < -1) s->nred++; continue; }
			if (head[x] < 0) count++;
			link[all[j]] = head[x];
			head[x] = all[j];
		}
		s->sym = get(count, sizeof *s->sym);
		s->to = get(count, sizeof *s->to);
		s->red = get(s->nred, sizeof *s->red);
		s->look = get((size_t)s->nred * words, sizeof *s->look);
		for (int j = 0, k = 0; j < n; j++) if (item[all[j]] < -1) s->red[k++] = -item[all[j]] - 1;
		qsort(s->red, s->nred, sizeof *s->red, cmpint);
		for (int x = 0; x < nsym; x++) {
			if (head[x] < 0) continue;
			int k = 0;
			for (int j = head[x]; j >= 0; j = link[j]) kern[k++] = j + 1;
			qsort(kern, k, sizeof *kern, cmpint);
			s->sym[s->ntrans] = x;
			s->to[s->ntrans++] = state(kern, k);
			if (x < nt) s->nterm++;
		}
	}
	free(all); free(kern); free(link); free(head);
}

// Which of s's moves is on symbol x
static int move(State *s, int x) {
	int a = 0, b = s->ntrans - 1;
	while (a < b) {
		int m = (a + b) / 2;
		if (s->sym[m] < x) a = m + 1; else b = m;
	}
	return a;
}

// ---- what can follow each reduction

static int (*edge)[2], nedge, cedge;
static void addedge(int a, int b) {
	edge = more(edge, nedge, &cedge, sizeof *edge);
	edge[nedge][0] = a;
	edge[nedge++][1] = b;
}
// Each edge's first set gets what the second has, until nothing changes
static void flow(unsigned *set) {
	for (bool again = true; again;) {
		again = false;
		for (int i = 0; i < nedge; i++) again |= join(set + edge[i][0] * words, set + edge[i][1] * words, words);
		for (int i = nedge; i-- > 0;) again |= join(set + edge[i][0] * words, set + edge[i][1] * words, words);
	}
	nedge = 0;
}

static void lookaheads(void) {
	int ngoto = 0;
	for (int i = 0; i < nstate; i++) {
		State *s = states[i];
		s->firstgoto = ngoto - s->nterm;
		ngoto += s->ntrans - s->nterm;
	}
	// what's read right after each goto, also past what can be empty
	unsigned *set = get((size_t)ngoto * words, sizeof *set);
	for (int i = 0; i < nstate; i++) {
		State *s = states[i];
		for (int j = s->nterm; j < s->ntrans; j++) {
			State *to = states[s->to[j]];
			int g = s->firstgoto + j;
			for (int k = 0; k < to->nterm; k++) put(set + g * words, to->sym[k]);
			for (int k = to->nterm; k < to->ntrans; k++)
				if (nullable[to->sym[k]]) addedge(g, to->firstgoto + k);
		}
	}
	flow(set);
	// a goto on the end of a rule is followed by what follows the rule's left side. Then each reduction gets
	// what follows the gotos it can lead to
	for (int pass = 0; pass < 2; pass++) {
		for (int i = 0; i < nstate; i++)
			for (int j = states[i]->nterm; j < states[i]->ntrans; j++) {
				int g = states[i]->firstgoto + j, x = states[i]->sym[j] - nt;
				for (int k = leftat[x]; k < leftat[x + 1]; k++) {
					State *s = states[i];
					int at = first[leftrules[k]];
					for (; item[at] >= 0; at++) {
						int m = move(s, item[at]);
						if (!pass && item[at] >= nt && tailnull[at + 1]) addedge(s->firstgoto + m, g);
						s = states[s->to[m]];
					}
					if (!pass) continue;
					int r = 0;
					while (s->red[r] != leftrules[k]) r++;
					join(s->look + r * words, set + g * words, words);
				}
			}
		if (!pass) flow(set);
	}
	free(set);
}

// ---- what to do in each state for each token

enum { ERR = INT_MIN };
static int *acts;        // the state to go to, -rule, ERR if it has to be an error, or 0
static Buf conflicts;

static void actions(void) {
	acts = get((size_t)nstate * nt, sizeof *acts);
	int *count = get(nrule, sizeof *count);
	for (int i = 0; i < nstate; i++) {
		State *s = states[i];
		int *a = acts + i * nt;
		for (int j = 0; j < s->nterm; j++) a[s->sym[j]] = s->to[j];
		// first what precedence decides, then what's left
		for (int j = 0; j < s->nred; j++) {
			Sym *pr = rules[s->red[j]].prec;
			unsigned *look = s->look + j * words;
			if (!pr || !pr->assoc) continue;
			for (int t = 0; t < nt; t++) {
				Sym *y = byidx[t];
				if (a[t] <= 0 || !y->assoc || !has(look, t)) continue;
				if (y->prec < pr->prec || (y->prec == pr->prec && y->assoc == 'l')) a[t] = 0;
				else if (y->prec == pr->prec && y->assoc == 'n') a[t] = ERR;
				else look[t / 32] &= ~(1u << t % 32);
			}
		}
		for (int j = 0; j < s->nred; j++) {
			int r = s->red[j];
			for (int t = 0; t < nt; t++) {
				if (a[t] == ERR || !has(s->look + j * words, t)) continue;
				if (!a[t]) a[t] = -r;
				else if (a[t] < 0) {
					s->rr++;
					addf(&conflicts, "state %d: reduce/reduce conflict on %s: rule %d is used, not %d\n", i, byidx[t]->name, -a[t], r);
				} else {
					s->sr++;
					addf(&conflicts, "state %d: shift/reduce conflict on %s: it's shifted, & rule %d isn't used\n", i, byidx[t]->name, r);
				}
			}
		}
		nsr += s->sr;
		nrr += s->rr;
		// The commonest reduction is done for all other tokens, & then without reading one if it's all there is.
		// Not where error can be shifted, as there errors should be seen at once
		memset(count, 0, nrule * sizeof *count);
		for (int t = 0; t < nt; t++) {
			if (a[t] >= 0 || a[t] == ERR) continue;
			int r = -a[t];
			rules[r].used = true;
			if (++count[r] > count[s->def]) s->def = r;
		}
		if (a[1] > 0) s->def = 0;
	}
	free(count);
}

// ---- the tables. Rows with gaps are put over each other in one table; check has the column each entry is for

static int *table, *check, ctable, ntable, ccheck, lowest;
static bool *based;      // the offsets that are taken, as two rows with the same one would be mixed up
static int nbased;

static int place(const int *col, const int *val, int n) {
	for (int at = -col[0];; at++) {
		int i = 0;
		while (at - lowest >= nbased) {
			based = realloc(based, nbased * 2 + 64);
			if (!based) die("out of memory");
			memset(based + nbased, 0, nbased + 64);
			nbased = nbased * 2 + 64;
		}
		if (based[at - lowest]) continue;
		for (; i < n; i++) if (at + col[i] < ntable && check[at + col[i]] >= 0) break;
		if (i < n) continue;
		based[at - lowest] = true;
		while (ntable <= at + col[n - 1]) {
			table = more(table, ntable, &ctable, sizeof *table);
			check = more(check, ntable, &ccheck, sizeof *check);
			table[ntable] = 0;
			check[ntable++] = -1;
		}
		for (i = 0; i < n; i++) { table[at + col[i]] = val[i]; check[at + col[i]] = col[i]; }
		return at;
	}
}

typedef struct { int *col, *val, n, who; } Row;
static int cmprow(const void *a, const void *b) {
	const Row *x = a, *y = b;
	return x->n != y->n ? (x->n < y->n) - (x->n > y->n) : cmpint(&x->who, &y->who);
}

static int *bases, *gotodef;   // by state, then by nonterminal

static void pack(void) {
	int n = nstate + nsym - nt;
	Row *row = get(n, sizeof *row);
	lowest = -nstate - nt;
	bases = get(n, sizeof *bases);
	gotodef = get(nsym - nt, sizeof *gotodef);
	for (int i = 0; i < nstate; i++) {
		int *a = acts + i * nt, k = 0;
		Row *r = &row[i];
		r->who = i;
		for (int t = 0; t < nt; t++) if (a[t] && a[t] != -states[i]->def) r->n++;
		r->col = get(r->n, sizeof *r->col);
		r->val = get(r->n, sizeof *r->val);
		for (int t = 0; t < nt; t++)
			if (a[t] && a[t] != -states[i]->def) { r->col[k] = t; r->val[k++] = a[t] == ERR ? 0 : a[t]; }
	}
	int *to = get(nstate, sizeof *to), *count = get(nstate, sizeof *count);
	for (int x = nt; x < nsym; x++) {
		Row *r = &row[nstate + x - nt];
		int best = 0, k = 0;
		r->who = nstate + x - nt;
		memset(count, 0, nstate * sizeof *count);
		for (int i = 0; i < nstate; i++) {
			State *s = states[i];
			int m = s->ntrans ? move(s, x) : 0;
			to[i] = s->ntrans && s->sym[m] == x ? s->to[m] : 0;
			if (to[i] && ++count[to[i]] > count[best]) best = to[i];
		}
		gotodef[x - nt] = best;
		for (int i = 0; i < nstate; i++) if (to[i] && to[i] != best) r->n++;
		r->col = get(r->n, sizeof *r->col);
		r->val = get(r->n, sizeof *r->val);
		for (int i = 0; i < nstate; i++) if (to[i] && to[i] != best) { r->col[k] = i; r->val[k++] = to[i]; }
	}
	free(to); free(count);
	qsort(row, n, sizeof *row, cmprow);
	for (int i = 0; i < n; i++) {
		Row *r = &row[i];
		// what's the same as the one before can share its place
		Row *q = i ? r - 1 : NULL;
		if (!r->n) bases[r->who] = lowest;
		else if (q && r->who < nstate && q->who < nstate && q->n == r->n
			&& !memcmp(q->col, r->col, r->n * sizeof *r->col) && !memcmp(q->val, r->val, r->n * sizeof *r->val))
			bases[r->who] = bases[q->who];
		else bases[r->who] = place(r->col, r->val, r->n);
	}
	for (int i = 0; i < n; i++) { free(row[i].col); free(row[i].val); }
	free(row);
}

// ---- y.output

static void addsyms(Buf *b, int r, int dot) {
	addf(b, "%s:", rules[r].left->name);
	for (int i = 0; i <= rules[r].n; i++) {
		if (i == dot) adds(b, " .");
		if (i < rules[r].n) addf(b, " %s", rules[r].right[i]->name);
	}
}

static void describe(Buf *b) {
	int *all = get(nitem, sizeof *all);
	adds(b, "Rules\n\n");
	for (int r = 0; r < nrule; r++) {
		addf(b, "%5d  ", r);
		addsyms(b, r, -1);
		adds(b, r && !rules[r].used ? "    (never used)\n" : "\n");
	}
	if (conflicts.n) { adds(b, "\nConflicts\n\n"); addbuf(b, &conflicts); }
	for (int i = 0; i < nstate; i++) {
		State *s = states[i];
		addf(b, "\nState %d\n\n", i);
		int n = closure(s, all);
		for (int j = 0; j < n; j++) {
			int at = all[j], end = at;
			while (item[end] >= 0) end++;
			int r = -item[end] - 1;
			if (j >= s->n && at != end) continue;
			addf(b, "%5d  ", r);
			addsyms(b, r, at - first[r]);
			adds(b, "\n");
		}
		adds(b, "\n");
		int *a = acts + i * nt;
		for (int t = 0; t < nt; t++) {
			if (!a[t] || a[t] == -s->def) continue;
			addf(b, "    %s  ", byidx[t]->name);
			if (a[t] == ERR) adds(b, "error\n");
			else if (a[t] < 0) addf(b, "reduce by rule %d\n", -a[t]);
			else addf(b, t ? "shift, go to state %d\n" : "accept, state %d\n", a[t]);
		}
		if (s->def) addf(b, "    anything else  reduce by rule %d\n", s->def);
		else if (s->ntrans) adds(b, "    anything else  error\n");
		else adds(b, "    done\n");
		for (int j = s->nterm; j < s->ntrans; j++) addf(b, "    %s  go to state %d\n", byidx[s->sym[j]]->name, s->to[j]);
	}
	adds(b, "\n");
	free(all);
}

// Also called when there's an error, so what it counts may not be all
static void summary(Buf *b) {
	int size = 0, nact = 0;
	for (int r = 0; r < nrule; r++) size += rules[r].n + 1;
	if (acts) for (int i = 0; i < nstate * nt; i++) nact += acts[i] != 0;
	addf(b, "Summary. Tables grow as needed, so none of these has a limit\n\n"
		"%5d tokens\n%5d nonterminals\n%5d rules\n%5d symbols in rules\n%5d states\n%5d actions\n%5d table entries\n"
		"%5d shift/reduce conflicts\n%5d reduce/reduce conflicts\n",
		nt, nsym - nt, nrule, size, nstate, nact, ntable, nsr, nrr);
}
static char *output(const char *end) {
	Buf b = {0};
	addf(&b, "%s%s", base, end);
	return b.s;
}
static void failed(void) {
	Buf b = {0};
	ondie = NULL;
	adds(&b, "There was an error, so this isn't all\n\n");
	summary(&b);
	if (report) writefile(&b, output(".output"));
}

// ---- the parser

// Whether the C before the rules declares name. With type set, as a typedef
static bool declared(const char *name, bool type) {
	for (int i = 0; i < 2; i++) {
		if (!code[i].n) continue;
		int depth = 0, len = strlen(name);
		bool bol = true, after = false, def = false;
		for (char *s = code[i].s; *s;) {
			int n = quoted(s);
			if (bol && *s == '#') {
				for (; *s && *s != '\n'; s++) if (*s == '\\' && s[1]) s++;
				continue;
			}
			if (n) { s += n; continue; }
			if (*s == '\n') bol = true;
			else if (!isspace((unsigned char)*s)) bol = false;
			if (idstart(*s)) {
				while (idchar(s[n])) n++;
				bool it = n == len && !memcmp(s, name, n);
				if (n == 7 && !memcmp(s, "typedef", 7) && !depth) def = true;
				if (it && !depth && (type ? def : after)) return true;
				// return yylex() isn't one, but depth says so already
				after = true;
				s += n;
				continue;
			}
			depth += brace(s);
			if (*s == '(' || *s == '[') depth++;
			if (*s == ')' || *s == ']') depth--;
			if (*s == ';' && !depth) def = false;
			if (!isspace((unsigned char)*s)) after = *s == '*' || (*s == ')' && after);
			s++;
		}
	}
	return false;
}

static void defines(Buf *b) {
	for (Sym *s = syms; s; s = s->next)
		if (s->token && !s->lit && s != errsym && idstart(s->name[0]) && !strchr(s->name, '.'))
			addf(b, "#define %s %d\n", s->name, s->num);
}

static void valuetype(Buf *b, bool inheader) {
	if (unionbody.n) {
		adds(b, "#ifndef YYSTYPE_IS_DECLARED\n#define YYSTYPE_IS_DECLARED 1\n");
		if (!inheader && !nolines) addline(b, unionline, file);
		adds(b, "typedef union YYSTYPE ");
		addbuf(b, &unionbody);
		adds(b, " YYSTYPE;\n#endif\n");
	} else if (!typed && !declared("YYSTYPE", true))
		adds(b, "#if !defined YYSTYPE && !defined YYSTYPE_IS_DECLARED\n#define YYSTYPE_IS_DECLARED 1\ntypedef int YYSTYPE;\n#endif\n");
}

static const char *const before[] = {
	"#define YYEMPTY (-2)",
	"#define YYEOF 0",
	"#define yyerrok (yyerrflag = 0)",
	"#define yyclearin (yychar = YYEMPTY)",
	"#define YYRECOVERING() (yyerrflag != 0)",
	"#define YYACCEPT goto yyacceptlab",
	"#define YYABORT goto yyabortlab",
	"#define YYERROR goto yyerrorlab",
	"/* a grammar can define this to tell what its state yys could have taken */",
	"#ifndef YYSYNTAX",
	"#define YYSYNTAX(yys) yyerror(\"syntax error\")",
	"#endif",
	"#ifndef YYINITDEPTH",
	"#define YYINITDEPTH 200",
	"#endif",
	"#ifndef YYMAXDEPTH",
	"#define YYMAXDEPTH 10000",
	"#endif",
	"",
	"int yychar, yynerrs;",
	"YYSTYPE yylval;",
	"static int yyerrflag;   /* 3 after an error, & one less for each token shifted */",
	"static YYSTYPE yynone;  /* the value of an empty rule */",
	"#if YYDEBUG",
	"int yydebug;",
	"#define YYTRACE(yyargs) do { if (yydebug) fprintf yyargs; } while (0)",
	"#else",
	"#define YYTRACE(yyargs) do { } while (0)",
	"#endif",
	"",
	NULL
};

static const char *const parser1[] = {
	"",
	"int yyparse(void)",
	"{",
	"	int yyss0[YYINITDEPTH], *yyss = yyss0, *yynewss;",
	"	YYSTYPE yyvs0[YYINITDEPTH], *yyvs = yyvs0, *yyvsp = yyvs0, *yynewvs;",
	"	YYSTYPE yyval;",
	"	int yysize = YYINITDEPTH, yytop = 0, yystate = 0, yylen = 0, yyresult = 0, yytok, yyn;",
	"",
	"	yychar = YYEMPTY;",
	"	yynerrs = 0;",
	"	yyerrflag = 0;",
	"	yyss[0] = 0;",
	"	yyvs[0] = yynone;",
	"",
	"	/* every goto is to a label further down, which is faster with c17 */",
	"	for (;;) {",
	"	if (0) YYERROR;",
	"	if (yystate == YYFINAL) goto yyacceptlab;",
	"	yyn = yypact[yystate];",
	"	/* a token is only read when it matters */",
	"	if (yyn == YYNOROW) goto yydefault;",
	"	if (yychar == YYEMPTY) {",
	"		yychar = yylex();",
	"		if (yychar <= 0) yychar = YYEOF;",
	"		YYTRACE((stderr, \"yacc: state %d, read %s\\n\", yystate, YYNAME(yychar)));",
	"	}",
	"	yytok = YYTRANSLATE(yychar);",
	"	yyn += yytok;",
	"	if (yyn < 0 || yyn > YYLAST || yycheck[yyn] != yytok) goto yydefault;",
	"	yyn = yytable[yyn];",
	"	if (yyn < 0) {",
	"		yyn = -yyn;",
	"		goto yyreduce;",
	"	}",
	"	if (yyn == 0) goto yyerrlab;",
	"	YYTRACE((stderr, \"yacc: state %d, shift %s, go to %d\\n\", yystate, YYNAME(yychar), yyn));",
	"	yystate = yyn;",
	"	yyval = yylval;",
	"	yychar = YYEMPTY;",
	"	if (yyerrflag > 0) yyerrflag--;",
	"	goto yypush;",
	"",
	"yydefault:",
	"	yyn = yydefact[yystate];",
	"	if (yyn == 0) goto yyerrlab;",
	"",
	"yyreduce:",
	"	yylen = yyr2[yyn];",
	"	yyval = yylen ? yyvsp[1 - yylen] : yynone;",
	"	YYTRACE((stderr, \"yacc: state %d, reduce by rule %d, %s\\n\", yystate, yyn, yyrule[yyn]));",
	"	switch (yyn) {",
	NULL
};

static const char *const parser2[] = {
	"	}",
	"	yytop -= yylen;",
	"	yyvsp -= yylen;",
	"	yylen = 0;",
	"	yytok = yyr1[yyn];",
	"	yystate = yyss[yytop];",
	"	yyn = yypgoto[yytok] + yystate;",
	"	if (yyn >= 0 && yyn <= YYLAST && yycheck[yyn] == yystate) yystate = yytable[yyn];",
	"	else yystate = yydefgoto[yytok];",
	"	goto yypush;",
	"",
	"yyerrlab:",
	"	if (yyerrflag == 0) {",
	"		yynerrs++;",
	"		YYSYNTAX(yystate);",
	"	}",
	"	if (yyerrflag == 3) {",
	"		/* nothing was shifted since the last error, so this token is in the way */",
	"		if (yychar == YYEOF) goto yyabortlab;",
	"		YYTRACE((stderr, \"yacc: state %d, error recovery drops %s\\n\", yystate, YYNAME(yychar)));",
	"		yychar = YYEMPTY;",
	"		continue;",
	"	}",
	"	yylen = 0;",
	"",
	"yyerrorlab:",
	"	yytop -= yylen;",
	"	yyvsp -= yylen;",
	"	yyerrflag = 3;",
	"	for (;;) {",
	"		yystate = yyss[yytop];",
	"		yyn = yypact[yystate];",
	"		if (yyn != YYNOROW) {",
	"			yyn += 1;",
	"			if (yyn >= 0 && yyn <= YYLAST && yycheck[yyn] == 1 && yytable[yyn] > 0) break;",
	"		}",
	"		if (yytop == 0) goto yyabortlab;",
	"		YYTRACE((stderr, \"yacc: error recovery leaves state %d\\n\", yystate));",
	"		yytop--;",
	"		yyvsp--;",
	"	}",
	"	YYTRACE((stderr, \"yacc: state %d, error recovery goes to %d\\n\", yystate, (int)yytable[yyn]));",
	"	yystate = yytable[yyn];",
	"	yyval = yylval;",
	"",
	"yypush:",
	"	if (++yytop == yysize) {",
	"		if (yysize >= YYMAXDEPTH) goto yynomem;",
	"		yysize = yysize > YYMAXDEPTH / 2 ? YYMAXDEPTH : yysize * 2;",
	"		yynewss = malloc(yysize * sizeof *yyss);",
	"		yynewvs = malloc(yysize * sizeof *yyvs);",
	"		if (!yynewss || !yynewvs) {",
	"			free(yynewss);",
	"			free(yynewvs);",
	"			goto yynomem;",
	"		}",
	"		memcpy(yynewss, yyss, yytop * sizeof *yyss);",
	"		memcpy(yynewvs, yyvs, yytop * sizeof *yyvs);",
	"		if (yyss != yyss0) {",
	"			free(yyss);",
	"			free(yyvs);",
	"		}",
	"		yyss = yynewss;",
	"		yyvs = yynewvs;",
	"		yyvsp = yyvs + yytop - 1;",
	"	}",
	"	yyss[yytop] = yystate;",
	"	*++yyvsp = yyval;",
	"	}",
	"",
	"yynomem:",
	"	yyerror(\"out of memory\");",
	"	yyresult = 2;",
	"	goto yyend;",
	"yyabortlab:",
	"	yyresult = 1;",
	"	goto yyend;",
	"yyacceptlab:",
	"	yyresult = 0;",
	"yyend:",
	"	if (yyss != yyss0) {",
	"		free(yyss);",
	"		free(yyvs);",
	"	}",
	"	return yyresult;",
	"}",
	NULL
};

static void addlines(Buf *b, const char *const *l) {
	for (; *l; l++) { adds(b, *l); adds(b, "\n"); }
}

static void proto(Buf *b, const char *ret, const char *what, const char *args) {
	char full[16];
	snprintf(full, sizeof full, "yy%s", what);
	Buf own = {0};
	addf(&own, "%s%s", prefix, what);
	// programs older than POSIX's prototypes have their own, as int yyerror(char *)
	if (!declared(full, false) && !declared(own.s, false))
		addf(b, "#ifndef %s\n%s %s(%s);\n#endif\n", own.s, ret, own.s, args);
	free(own.s);
}

static void parser(Buf *b, const char *self) {
	adds(b, "/* Made by yacc from ");
	// a name with the end of a comment in it would end this one
	if (!strstr(file, "*/") && !strchr(file, '\n')) adds(b, file);
	else adds(b, "a grammar");
	adds(b, " */\n");
	if (strcmp(prefix, "yy")) {
		static const char *const names[] = { "parse", "lex", "error", "lval", "char", "debug", "nerrs" };
		for (int i = 0; i < 7; i++) addf(b, "#define yy%s %s%s\n", names[i], prefix, names[i]);
	}
	if (code[0].n) { addbuf(b, &code[0]); if (!nolines) addline(b, b->lines + 2, self); }
	adds(b, "#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n");
	defines(b);
	valuetype(b, false);
	if (code[1].n) addbuf(b, &code[1]);
	if (!nolines) addline(b, b->lines + 2, self);
	proto(b, "void", "error", "const char *");
	proto(b, "int", "lex", "void");
	adds(b, "int yyparse(void);\n");
	addf(b, "#ifndef YYDEBUG\n#define YYDEBUG %d\n#endif\n", debug);
	addlines(b, before);

	int final = states[0]->to[move(states[0], start->idx)];
	State *f = states[final];
	addf(b, "#define YYFINAL %d\n#define YYLAST %d\n#define YYNOROW (%d)\n", f->to[move(f, 0)], ntable - 1, lowest);
	addf(b, "#define YYTRANSLATE(yyt) ((yyt) > %d ? 2 : yytranslate[yyt])\n", maxnum);
	int *v = get(maxnum + 1 + nrule + nstate, sizeof *v);
	for (int i = 0; i <= maxnum; i++) v[i] = bynum[i] ? bynum[i]->idx : 2;
	array(b, "yytranslate", v, maxnum + 1);
	for (int r = 0; r < nrule; r++) v[r] = rules[r].left->idx - nt;
	array(b, "yyr1", v, nrule);
	for (int r = 0; r < nrule; r++) v[r] = rules[r].n;
	array(b, "yyr2", v, nrule);
	for (int i = 0; i < nstate; i++) v[i] = states[i]->def;
	array(b, "yydefact", v, nstate);
	free(v);
	array(b, "yypact", bases, nstate);
	array(b, "yypgoto", bases + nstate, nsym - nt);
	array(b, "yydefgoto", gotodef, nsym - nt);
	array(b, "yytable", table, ntable);
	array(b, "yycheck", check, ntable);
	adds(b, "#if YYDEBUG\nstatic const char *const yyname[] = {\n");
	for (int t = 0; t < nt; t++) { adds(b, "\t"); addq(b, byidx[t]->name); adds(b, ",\n"); }
	adds(b, "};\n#define YYNAME(yyt) yyname[YYTRANSLATE(yyt)]\nstatic const char *const yyrule[] = {\n");
	for (int r = 0; r < nrule; r++) {
		Buf s = {0};
		addsyms(&s, r, -1);
		adds(b, "\t");
		addq(b, s.s);
		adds(b, ",\n");
		free(s.s);
	}
	adds(b, "};\n#endif\n");

	addlines(b, parser1);
	for (int r = 0; r < nrule; r++) {
		if (!rules[r].act) continue;
		addf(b, "	case %d:\n", r);
		if (!nolines) addline(b, rules[r].actline, file);
		adds(b, rules[r].act);
		adds(b, "\n");
		if (!nolines) addline(b, b->lines + 2, self);
		adds(b, "	break;\n");
	}
	addlines(b, parser2);
	if (*p) {
		p += 2;
		if (!nolines) addline(b, line, file);
		adds(b, p);
		if (b->s[b->n - 1] != '\n') adds(b, "\n");
	}
}

int main(int argc, char **argv) {
	bool header = false;
	char *in = NULL;
	tool = "yacc";
	for (int c; (c = option(argc, argv, "b:dlp:tv")) != -1;) switch (c) {
	case 0: if (in) usage(); in = optarg; break;
	case 'b': base = optarg; break;
	case 'd': header = true; break;
	case 'l': nolines = true; break;
	case 'p': prefix = optarg; break;
	case 't': debug = true; break;
	case 'v': report = true; break;
	default: usage();
	}
	if (!in) usage();
	Buf src = {0}, out = {0};
	adds(&src, "");
	addfile(&src, in);
	file = in;
	line = 1;
	p = src.s;
	ondie = failed;
	endsym = find("$end");
	errsym = find("error");
	endsym->token = errsym->token = true;
	errsym->num = 256;
	declarations();
	grammar();
	char *rest = p;
	int restline = line;
	numbers();
	words = (nt + 31) / 32;
	setup();
	makestates();
	lookaheads();
	actions();
	pack();

	file = NULL;
	int never = 0;
	for (int r = 1; r < nrule; r++) never += !rules[r].used;
	if (never) warn("%d rule%s never used", never, never == 1 ? " is" : "s are");
	bool bad = expected >= 0 && (nsr != expected || nrr);
	if (bad || (expected < 0 && nsr + nrr)) warn("%d shift/reduce & %d reduce/reduce conflicts", nsr, nrr);
	if (report) {
		describe(&out);
		summary(&out);
		writefile(&out, output(".output"));
		out = (Buf){0};
	}
	ondie = NULL;
	if (bad) die("%%expect says %d", expected);
	file = in;
	line = restline;
	p = rest;
	char *self = output(".tab.c");
	parser(&out, self);
	file = NULL;
	writefile(&out, self);
	if (header) {
		out = (Buf){0};
		defines(&out);
		// a program with its own YYSTYPE has to say so itself before it includes this
		bool own = !unionbody.n && (typed || (code[0].n && strstr(code[0].s, "YYSTYPE")));
		if (!own) {
			valuetype(&out, true);
			addf(&out, "extern YYSTYPE %slval;\n", prefix);
		}
		addf(&out, "int %sparse(void);\n", prefix);
		writefile(&out, output(".tab.h"));
	}
	return 0;
}
