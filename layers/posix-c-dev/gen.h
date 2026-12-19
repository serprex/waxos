// What yacc & lex share: both read a file with C in it & write C
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <stdarg.h>
#include <ctype.h>
#include <limits.h>
#include <unistd.h>

static const char *tool, *file;  // who we are & what's being read
static int line;

static void say(const char *f, va_list ap) {
	if (file) fprintf(stderr, "%s: %s:%d: ", tool, file, line);
	else fprintf(stderr, "%s: ", tool);
	vfprintf(stderr, f, ap);
	putc('\n', stderr);
}
static void (*ondie)(void);
static _Noreturn void die(const char *f, ...) {
	va_list ap;
	va_start(ap, f);
	say(f, ap);
	va_end(ap);
	if (ondie) ondie();
	exit(1);
}
static void warn(const char *f, ...) {
	va_list ap;
	va_start(ap, f);
	say(f, ap);
	va_end(ap);
}

// n things of size z, all 0
static void *get(size_t n, size_t z) {
	void *p = calloc(n ? n : 1, z);
	if (!p) die("out of memory");
	return p;
}
// Makes room in p for at least one more than n
static void *more(void *p, int n, int *cap, size_t z) {
	if (n < *cap) return p;
	*cap = *cap ? *cap * 2 : 64;
	p = realloc(p, *cap * z);
	if (!p) die("out of memory");
	return p;
}

// Text being made. It has a 0 after it
typedef struct { char *s; int n, cap, lines; } Buf;

static void addn(Buf *b, const char *s, int n) {
	for (int i = 0; i < n; i++) {
		b->s = more(b->s, b->n + 1, &b->cap, 1);
		if (s[i] == '\n') b->lines++;
		b->s[b->n++] = s[i];
	}
	b->s = more(b->s, b->n, &b->cap, 1);
	b->s[b->n] = 0;
}
static void adds(Buf *b, const char *s) { addn(b, s, strlen(s)); }
static void addf(Buf *b, const char *f, ...) {
	va_list ap;
	va_start(ap, f);
	int n = vsnprintf(NULL, 0, f, ap);
	va_end(ap);
	char *s = get(n + 1, 1);
	va_start(ap, f);
	vsnprintf(s, n + 1, f, ap);
	va_end(ap);
	addn(b, s, n);
	free(s);
}
static void addbuf(Buf *b, Buf *c) { if (c->n) addn(b, c->s, c->n); }
static char *copy(const char *s, int n) {
	char *p = get(n + 1, 1);
	memcpy(p, s, n);
	return p;
}
// As a C string, with its quotes
static void addq(Buf *b, const char *s) {
	adds(b, "\"");
	for (; *s; s++) {
		if (*s == '"' || *s == '\\') addn(b, "\\", 1);
		addn(b, s, 1);
	}
	adds(b, "\"");
}
static void addline(Buf *b, int n, const char *name) {
	addf(b, "#line %d ", n);
	addq(b, name);
	adds(b, "\n");
}
// An array of constants, as short if they fit
static void array(Buf *b, const char *name, const int *v, int n) {
	bool small = true;
	for (int i = 0; i < n; i++) if (v[i] > 32767 || v[i] < -32767) small = false;
	addf(b, "static const %s %s[%d] = {", small ? "short" : "int", name, n ? n : 1);
	for (int i = 0; i < n; i++) addf(b, "%s%d,", i % 16 ? " " : "\n\t", v[i]);
	adds(b, n ? "\n};\n" : "0};\n");
}

// How long the comment, string or character constant at s is, 0 if there's none
static int quoted(const char *s) {
	int i = 1;
	if (*s == '/' && s[1] == '*') {
		char *e = strstr(s + 2, "*/");
		return e ? e + 2 - s : (int)strlen(s);
	}
	if (*s == '/' && s[1] == '/') return strcspn(s, "\n");
	if (*s != '"' && *s != '\'') return 0;
	// one with no end stops at the line's, as in #error don't
	for (; s[i] && s[i] != '\n'; i++) {
		if (s[i] == *s) return i + 1;
		if (s[i] == '\\' && s[i + 1]) i++;
	}
	return i;
}
// 1 at {, -1 at }, which C also lets one write <% & %>
static int brace(const char *s) {
	if (*s == '{' || (*s == '<' && s[1] == '%')) return 1;
	return *s == '}' || (*s == '%' && s[1] == '>') ? -1 : 0;
}
static bool idstart(int c) { return isalpha((unsigned char)c) || c == '_'; }
static bool idchar(int c) { return isalnum((unsigned char)c) || c == '_'; }

// The value of the escape at *s, which is after its backslash. Moves *s past it
static int escape(char **s) {
	static const char from[] = "abfnrtv", to[] = "\a\b\f\n\r\t\v";
	int c = (unsigned char)*(*s)++, v = 0;
	char *e = c ? strchr(from, c) : NULL;
	if (e) return to[e - from];
	if (c >= '0' && c <= '7') {
		v = c - '0';
		for (int i = 0; i < 2 && **s >= '0' && **s <= '7'; i++) v = v * 8 + *(*s)++ - '0';
		if (v > 255) die("this escape is too large for a character");
		return v;
	}
	if (c == 'x' && isxdigit((unsigned char)**s)) {
		for (; isxdigit((unsigned char)**s); (*s)++) {
			v = v * 16 + (isdigit((unsigned char)**s) ? **s - '0' : (**s | 32) - 'a' + 10);
			if (v > 255) die("this escape is too large for a character");
		}
		return v;
	}
	return c;
}

static void addfile(Buf *b, const char *name) {
	FILE *f = strcmp(name, "-") ? fopen(name, "r") : stdin;
	char part[4096];
	int n;
	if (!f) die("%s: can't read it", name);
	while ((n = fread(part, 1, sizeof part, f)) > 0) {
		if (memchr(part, 0, n)) die("%s: it isn't text", name);
		addn(b, part, n);
	}
	if (ferror(f)) die("%s: can't read it", name);
	if (f != stdin) fclose(f);
}
static void writefile(Buf *b, const char *name) {
	FILE *f = name ? fopen(name, "w") : stdout;
	if (!f) die("%s: can't write it", name);
	if (b->n) fwrite(b->s, 1, b->n, f);
	if (fflush(f) || ferror(f) || (name && fclose(f))) die("%s: can't write it", name ? name : "stdout");
}

// getopt, but options may come after operands too. Gives 0 for an operand, which is in optarg, & -1 at the end
static int option(int argc, char **argv, const char *opts) {
	static bool only;
	if (!only) {
		int before = optind, c = getopt(argc, argv, opts);
		if (c != -1) return c;
		only = optind > before && !strcmp(argv[optind - 1], "--");
	}
	if (optind >= argc) return -1;
	optarg = argv[optind++];
	return 0;
}
