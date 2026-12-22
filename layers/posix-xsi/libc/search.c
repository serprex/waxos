// <search.h>: tables, lists & trees
#include <search.h>
#include <stdlib.h>
#include <string.h>

// A hash table of lists. An entry stays where it is, so the pointers we give stay good, & it's never full
struct node { ENTRY e; struct node *next; };
static struct node **tab;
static size_t mask;

int hcreate(size_t n) {
	size_t k = 16;
	while (k < n && k < 1 << 24) k *= 2;
	hdestroy();
	tab = calloc(k, sizeof *tab);
	mask = k - 1;
	return tab != NULL;
}
void hdestroy(void) {
	for (size_t i = 0; tab && i <= mask; i++)
		for (struct node *p = tab[i], *n; p; p = n) { n = p->next; free(p); }
	free(tab);
	tab = NULL;
}
ENTRY *hsearch(ENTRY e, ACTION act) {
	unsigned h = 0;
	if (!tab) return NULL;
	for (const char *s = e.key; *s; s++) h = h * 31 + (unsigned char)*s;
	struct node **b = &tab[(h ^ h >> 15) & mask], *p;
	for (p = *b; p; p = p->next) if (!strcmp(p->e.key, e.key)) return &p->e;
	if (act != ENTER || !(p = malloc(sizeof *p))) return NULL;
	*p = (struct node){ e, *b };
	*b = p;
	return &p->e;
}

struct link { struct link *next, *prev; };
void insque(void *a, void *b) {
	struct link *e = a, *p = b;
	e->next = p ? p->next : NULL;
	e->prev = p;
	if (e->next) e->next->prev = e;
	if (p) p->next = e;
}
void remque(void *a) {
	struct link *e = a;
	if (e->next) e->next->prev = e->prev;
	if (e->prev) e->prev->next = e->next;
}

typedef int (*Cmp)(const void *, const void *);
void *lfind(const void *k, const void *base, size_t *n, size_t w, Cmp cmp) {
	const char *p = base;
	for (size_t i = 0; i < *n; i++, p += w) if (!cmp(k, p)) return (void *)p;
	return NULL;
}
void *lsearch(const void *k, void *base, size_t *n, size_t w, Cmp cmp) {
	void *p = lfind(k, base, n, w, cmp);
	return p ? p : memcpy((char *)base + (*n)++ * w, k, w);
}

// An AVL tree: the sides of each node differ by at most 1 in height, so it's never deeper than 48
struct tree { const void *key; struct tree *kid[2]; int high; };
enum { DEEP = 48 };
static int high(struct tree *t) { return t ? t->high : 0; }
static void measure(struct tree *t) {
	int a = high(t->kid[0]), b = high(t->kid[1]);
	t->high = (a > b ? a : b) + 1;
}
// lifts the kid on side s over t
static struct tree *lift(struct tree *t, int s) {
	struct tree *k = t->kid[s];
	t->kid[s] = k->kid[!s];
	k->kid[!s] = t;
	measure(t);
	measure(k);
	return k;
}
// evens out each tree on the way back up to the root
static void even(struct tree ***way, int n) {
	while (n--) {
		struct tree *t = *way[n];
		if (!t) continue;
		int d = high(t->kid[1]) - high(t->kid[0]);
		if (d > 1 || d < -1) {
			int s = d > 0;
			struct tree *k = t->kid[s];
			if (high(k->kid[!s]) > high(k->kid[s])) t->kid[s] = lift(k, !s);
			*way[n] = lift(t, s);
		} else measure(t);
	}
}
void *tfind(const void *k, void *const *root, Cmp cmp) {
	struct tree *t = root ? *root : NULL;
	while (t) {
		int c = cmp(k, t->key);
		if (!c) break;
		t = t->kid[c > 0];
	}
	return t;
}
void *tsearch(const void *k, void **root, Cmp cmp) {
	struct tree **way[DEEP], **p = (struct tree **)root;
	int n = 0;
	if (!root) return NULL;
	while (*p) {
		int c = cmp(k, (*p)->key);
		if (!c) return *p;
		way[n++] = p;
		p = &(*p)->kid[c > 0];
	}
	struct tree *t = malloc(sizeof *t);
	if (!t) return NULL;
	*t = (struct tree){ k, { NULL, NULL }, 1 };
	*p = t;
	even(way, n);
	return t;
}
void *tdelete(const void *restrict k, void **restrict root, Cmp cmp) {
	struct tree **way[DEEP], **p = (struct tree **)root, *t;
	int n = 0;
	if (!root) return NULL;
	for (;;) {
		if (!*p) return NULL;
		int c = cmp(k, (*p)->key);
		if (!c) break;
		way[n++] = p;
		p = &(*p)->kid[c > 0];
	}
	t = *p;
	// the root has no parent, so any pointer that isn't NULL will do
	void *up = n ? (void *)*way[n - 1] : (void *)root;
	if (t->kid[0] && t->kid[1]) {
		// the next larger one takes its place
		int at = n;
		way[n++] = p;
		struct tree **q = &t->kid[1], *s;
		while ((*q)->kid[0]) { way[n++] = q; q = &(*q)->kid[0]; }
		s = *q;
		*q = s->kid[1];
		s->kid[0] = t->kid[0];
		s->kid[1] = t->kid[1];
		*p = s;
		if (n > at + 1) way[at + 1] = &s->kid[1];
	} else *p = t->kid[!t->kid[0]];
	free(t);
	even(way, n);
	return up;
}
static void walk(const struct tree *t, void (*f)(const void *, VISIT, int), int level) {
	if (!t) return;
	if (!t->kid[0] && !t->kid[1]) { f(t, leaf, level); return; }
	f(t, preorder, level);
	walk(t->kid[0], f, level + 1);
	f(t, postorder, level);
	walk(t->kid[1], f, level + 1);
	f(t, endorder, level);
}
void twalk(const void *t, void (*f)(const void *, VISIT, int)) { walk(t, f, 0); }
