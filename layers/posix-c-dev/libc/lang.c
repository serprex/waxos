// What programs ask of a locale. C & C.UTF-8 differ only in their text's bytes, & messages are never translated
#include "wax.h"
#include <langinfo.h>
#include <libintl.h>
#include <locale.h>
#include <math.h>
#include <monetary.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// By the numbers in langinfo.h
static const char *const info[] = {
	"ASCII", ".", "", "-", "^[yY]", "^[nN]", "%a %b %e %H:%M:%S %Y", "%m/%d/%y", "%H:%M:%S", "%I:%M:%S %p", "AM", "PM", "", "", "", "", "",
	"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat",
	"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
	"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
};
char *nl_langinfo(nl_item i) {
	if (i == CODESET && __mbmax > 1) return "UTF-8";
	return (char *)(i >= 0 && i < (int)(sizeof info / sizeof *info) ? info[i] : "");
}

// waxos has no gencat to make a catalog, so there are none to open
nl_catd catopen(const char *n, int fl) { (void)n; (void)fl; errno = ENOENT; return (nl_catd)-1; }
char *catgets(nl_catd d, int set, int msg, const char *s) { (void)d; (void)set; (void)msg; return (char *)s; }
int catclose(nl_catd d) { (void)d; errno = EBADF; return -1; }

char *gettext(const char *s) { return (char *)s; }
char *dgettext(const char *d, const char *s) { (void)d; return (char *)s; }
char *dcgettext(const char *d, const char *s, int c) { (void)d; (void)c; return (char *)s; }
char *ngettext(const char *a, const char *b, unsigned long n) { return (char *)(n == 1 ? a : b); }
char *dngettext(const char *d, const char *a, const char *b, unsigned long n) { (void)d; return ngettext(a, b, n); }
char *dcngettext(const char *d, const char *a, const char *b, unsigned long n, int c) { (void)d; (void)c; return ngettext(a, b, n); }

// Sets *p to a copy of s, & gives it
static char *keep(char **p, const char *s) {
	char *t = strdup(s);
	if (!t) return NULL;
	free(*p);
	return *p = t;
}
char *textdomain(const char *d) {
	static char *now;
	if (d) return keep(&now, *d ? d : "messages");
	return now ? now : "messages";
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
	struct bound *b = find(d, dir != NULL);
	if (dir) return b ? keep(&b->dir, dir) : NULL;
	return b && b->dir ? b->dir : d && *d ? "/usr/share/locale" : NULL;
}
char *bind_textdomain_codeset(const char *d, const char *set) {
	struct bound *b = find(d, set != NULL);
	if (set) return b ? keep(&b->set, set) : NULL;
	return b ? b->set : NULL;
}

static int num(const char **f) {
	int n = 0;
	while (**f >= '0' && **f <= '9' && n < 100000000) n = n * 10 + *(*f)++ - '0';
	return n;
}
// C has no currency & no groups, so that's an amount with 2 digits after the point
static ssize_t money(char *s, size_t max, const char *f, va_list ap) {
	size_t n = 0;
	#define PUT(c) do { if (n >= max) goto full; s[n++] = (c); } while (0)
	while (*f) {
		if (*f != '%') { PUT(*f++); continue; }
		int fill = ' ', paren = 0, left = 0, width, digits = -1, prec = 2;
		for (f++;; f++) {
			if (*f == '=' && f[1]) fill = *++f;
			else if (*f == '(') paren = 1;
			else if (*f == '-') left = 1;
			else if (*f != '^' && *f != '+' && *f != '!') break;
		}
		width = num(&f);
		if (*f == '#') { f++; digits = num(&f); }
		if (*f == '.') { f++; prec = num(&f); }
		if (*f == '%') { f++; PUT('%'); continue; }
		if (*f != 'n' && *f != 'i') { errno = EINVAL; return -1; }
		f++;
		double v = va_arg(ap, double);
		int neg = signbit(v) != 0, len = snprintf(NULL, 0, "%.*f", prec, fabs(v)), whole = prec ? len - prec - 1 : len;
		int pad = isfinite(v) && digits > whole ? digits - whole : 0;
		// with #, amounts of both signs line up
		int side = neg || digits >= 0, total = side + pad + len + (side && paren);
		char *b = malloc(len + 1);
		if (!b) return -1;
		snprintf(b, len + 1, "%.*f", prec, fabs(v));
		if (n + total >= max || (width > total && n + width >= max)) { free(b); goto full; }
		if (!left) for (int i = total; i < width; i++) s[n++] = ' ';
		if (side) s[n++] = !neg ? ' ' : paren ? '(' : '-';
		for (int i = 0; i < pad; i++) s[n++] = fill;
		memcpy(s + n, b, len);
		n += len;
		free(b);
		if (side && paren) s[n++] = neg ? ')' : ' ';
		if (left) for (int i = total; i < width; i++) s[n++] = ' ';
	}
	PUT(0);
	return n - 1;
full:
	errno = E2BIG;
	return -1;
}
ssize_t strfmon(char *restrict s, size_t max, const char *restrict f, ...) { va_list ap; va_start(ap, f); return money(s, max, f, ap); }
ssize_t strfmon_l(char *restrict s, size_t max, locale_t l, const char *restrict f, ...) { va_list ap; (void)l; va_start(ap, f); return money(s, max, f, ap); }
