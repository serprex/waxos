// gettext & catopen. mo.wa finds messages in .mo files, & makes the names of those
#include "wax.h"
#include <fcntl.h>
#include <libintl.h>
#include <locale.h>
#include <nl_types.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define DIR "/usr/share/locale"

int __mook(const char *file, int size);
char *__moget(const char *file, const char *id, int plural, unsigned n, const char *codeset);
int __mopath(char *out, int k, const char *dir, const char *langs, const char *locale, const char *cat, const char *domain);

// All of a file, with a 0 after it, or NULL with errno set
static char *load1(const char *p, int *size) {
	int fd = open(p, O_RDONLY | O_CLOEXEC), n = 0, room = 0, k;
	char *b = NULL;
	if (fd < 0) return NULL;
	for (;;) {
		if (room - n < 2) {
			char *t = realloc(b, room = room * 2 + 4096);
			if (!t) break;
			b = t;
		}
		k = read(fd, b + n, room - n - 1);
		if (k < 0) break;
		if (!k) {
			__close(fd);
			b[n] = 0;
			*size = n;
			return b;
		}
		n += k;
	}
	k = errno;
	free(b);
	__close(fd);
	errno = k;
	return NULL;
}
static char *load(const char *p, int *size) { WHOLE(char *, load1(p, size)); }

// Sets *p to a copy of s, & gives it. One that's the same stays, as other threads may be using it
static char *keep(char **p, const char *s) {
	if (*p && !strcmp(*p, s)) return *p;
	char *t = strdup(s);
	if (!t) return NULL;
	free(*p);
	return *p = t;
}
static char *domain;
char *textdomain(const char *d) {
	LOCK(L_TEXTS);
	char *r = d ? keep(&domain, *d ? d : "messages") : domain ? domain : "messages";
	UNLOCK(L_TEXTS);
	return r;
}
// What was bound to each domain, so it can be asked for
struct bound { struct bound *next; char *dir, *set, *name; };
static struct bound *find(const char *d, int make) {
	static struct bound *all;
	struct bound *b = all;
	if (!d || !*d) return NULL;
	while (b && strcmp(b->name, d)) b = b->next;
	if (b || !make) return b;
	b = calloc(1, sizeof *b);
	if (!b) return NULL;
	if (!keep(&b->name, d)) { free(b); return NULL; }
	b->next = all;
	return all = b;
}
char *bindtextdomain(const char *d, const char *dir) {
	LOCK(L_TEXTS);
	struct bound *b = find(d, dir != NULL);
	char *r = dir ? b ? keep(&b->dir, dir) : NULL : b && b->dir ? b->dir : d && *d ? DIR : NULL;
	UNLOCK(L_TEXTS);
	return r;
}
char *bind_textdomain_codeset(const char *d, const char *set) {
	LOCK(L_TEXTS);
	struct bound *b = find(d, set != NULL);
	char *r = !b ? NULL : set ? keep(&b->set, set) : b->set;
	UNLOCK(L_TEXTS);
	return r;
}

// The files that were looked for. They're kept, as texts from them may be in use. data is NULL for those that aren't there
struct file { struct file *next; char *data; char name[]; };
static char *file(const char *p) {
	static struct file *all;
	struct file *f = all;
	int size;
	while (f && strcmp(f->name, p)) f = f->next;
	if (!f) {
		if (!(f = malloc(sizeof *f + strlen(p) + 1))) return NULL;
		strcpy(f->name, p);
		f->data = load(p, &size);
		if (f->data && !__mook(f->data, size)) { free(f->data); f->data = NULL; }
		f->next = all;
		all = f;
	}
	return f->data;
}
// l is NULL for the locale in use, & b is for a message without a plural
static char *look(const char *d, const char *a, const char *b, unsigned long n, int c, locale_t l) {
	static const char cats[][12] = { "", "LC_COLLATE", "LC_CTYPE", "LC_MESSAGES", "LC_MONETARY", "LC_NUMERIC", "LC_TIME" };
	char *none = (char *)(b && n != 1 ? b : a), *path, *data = NULL, *s = NULL;
	int was = errno;
	if (c <= 0 || c > LC_TIME || !__isutf8(c, l)) return none;
	LOCK(L_TEXTS);
	if (!d || !*d) d = textdomain(NULL);
	const char *dir = bindtextdomain(d, NULL), *langs = getenv("LANGUAGE"), *set = bind_textdomain_codeset(d, NULL);
	if (!langs) langs = "";
	if (!set) set = __isutf8(LC_CTYPE, l) ? "UTF-8" : "ASCII";
	path = malloc(strlen(dir) + strlen(langs) + strlen(d) + 64);
	if (path) {
		for (int k = 0; !data && __mopath(path, k, dir, langs, "C.UTF-8", cats[c], d); k++) data = file(path);
		if (data) s = __moget(data, a, b != NULL, n, set);
		free(path);
	}
	UNLOCK(L_TEXTS);
	errno = was;
	return s ? s : none;
}
char *gettext(const char *s) { return look(NULL, s, NULL, 0, LC_MESSAGES, NULL); }
char *dgettext(const char *d, const char *s) { return look(d, s, NULL, 0, LC_MESSAGES, NULL); }
char *dcgettext(const char *d, const char *s, int c) { return look(d, s, NULL, 0, c, NULL); }
char *ngettext(const char *a, const char *b, unsigned long n) { return look(NULL, a, b, n, LC_MESSAGES, NULL); }
char *dngettext(const char *d, const char *a, const char *b, unsigned long n) { return look(d, a, b, n, LC_MESSAGES, NULL); }
char *dcngettext(const char *d, const char *a, const char *b, unsigned long n, int c) { return look(d, a, b, n, c, NULL); }
char *gettext_l(const char *s, locale_t l) { return look(NULL, s, NULL, 0, LC_MESSAGES, l); }
char *dgettext_l(const char *d, const char *s, locale_t l) { return look(d, s, NULL, 0, LC_MESSAGES, l); }
char *dcgettext_l(const char *d, const char *s, int c, locale_t l) { return look(d, s, NULL, 0, c, l); }
char *ngettext_l(const char *a, const char *b, unsigned long n, locale_t l) { return look(NULL, a, b, n, LC_MESSAGES, l); }
char *dngettext_l(const char *d, const char *a, const char *b, unsigned long n, locale_t l) { return look(d, a, b, n, LC_MESSAGES, l); }
char *dcngettext_l(const char *d, const char *a, const char *b, unsigned long n, int c, locale_t l) { return look(d, a, b, n, c, l); }

// A catalog, see posix/user/gencat. Its messages are in order
struct msg { int set, id; char *text; };
struct cat { int n; char *data; struct msg m[]; };

static struct cat *parse(char *s) {
	int n = 0;
	if (strncmp(s, "waxcat 1\n", 9)) return NULL;
	s += 9;
	for (char *p = s; *p; p++) n += *p == '\n';
	struct cat *c = malloc(sizeof *c + n * sizeof *c->m);
	if (!c) return NULL;
	c->n = n;
	for (int i = 0; i < n; i++) {
		char *o;
		c->m[i].set = strtol(s, &s, 10);
		c->m[i].id = strtol(s, &s, 10);
		if (*s != ' ') { free(c); return NULL; }
		c->m[i].text = o = ++s;
		for (; *s != '\n'; s++) *o++ = *s != '\\' ? *s : *++s == 'n' ? '\n' : *s;
		*o = 0;
		s++;
	}
	return c;
}
// A name without a / is DIR/LOCALE/LC_MESSAGES/name.cat. There's no NLSPATH, which is XSI
nl_catd catopen(const char *name, int fl) {
	char *path = NULL, *data;
	struct cat *c;
	int size;
	if (!strchr(name, '/')) {
		const char *l = fl & NL_CAT_LOCALE ? __isutf8(LC_MESSAGES, NULL) ? "C.UTF-8" : "C" : getenv("LANG");
		if (!l || !*l) l = "C";
		if (!*name || strchr(l, '/')) { errno = ENOENT; return (nl_catd)-1; }
		path = malloc(sizeof DIR + strlen(l) + strlen(name) + 32);
		if (!path) return (nl_catd)-1;
		strcat(strcat(strcat(strcat(strcpy(path, DIR "/"), l), "/LC_MESSAGES/"), name), ".cat");
	}
	data = load(path ? path : name, &size);
	free(path);
	if (!data) return (nl_catd)-1;
	// a 0 in it would hide the rest
	c = strlen(data) == size ? parse(data) : NULL;
	if (!c) { free(data); errno = ENOENT; return (nl_catd)-1; }
	c->data = data;
	return c;
}
char *catgets(nl_catd d, int set, int id, const char *s) {
	struct cat *c = d;
	int low = 0, high;
	if (!c || d == (nl_catd)-1) { errno = EBADF; return (char *)s; }
	high = c->n;
	while (low < high) {
		int mid = (low + high) / 2;
		struct msg *m = &c->m[mid];
		if (m->set == set && m->id == id) return m->text;
		if (m->set < set || (m->set == set && m->id < id)) low = mid + 1;
		else high = mid;
	}
	errno = ENOMSG;
	return (char *)s;
}
int catclose(nl_catd d) {
	struct cat *c = d;
	if (!c || d == (nl_catd)-1) { errno = EBADF; return -1; }
	free(c->data);
	free(c);
	return 0;
}
