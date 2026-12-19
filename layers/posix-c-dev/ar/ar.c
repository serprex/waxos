// ar -d|-m|-p|-q|-r|-t|-x [-cCosTuv] [-a|-b|-i name] archive file..
// Keeps files in one, as libraries for c17. It writes no table of symbols, as c17 doesn't read one, so -s does nothing
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>

typedef struct Mem { struct Mem *next; char *name, *data; int size, mode, uid, gid; long long time; } Mem;

static Mem *mem;
static char *ar, **files;
static int nfile;
static bool *seen, verbose;

static _Noreturn void fail(const char *a, const char *b) {
	fprintf(stderr, "ar: %s: %s\n", a, b);
	exit(1);
}
static void *get(size_t n) {
	void *p = calloc(1, n ? n : 1);
	if (!p) fail(ar, "out of memory");
	return p;
}
static char *base(char *p) {
	char *s = strrchr(p, '/');
	return s ? s + 1 : p;
}
// Whether name is among the files given, or none were
static bool chosen(const char *name) {
	if (!nfile) return true;
	for (int i = 0; i < nfile; i++)
		if (!seen[i] && !strcmp(base(files[i]), name)) return seen[i] = true;
	return false;
}

static char *readall(const char *path, int *n) {
	FILE *f = fopen(path, "rb");
	if (!f) return NULL;
	int cap = 65536, r;
	char *p = get(cap);
	*n = 0;
	while ((r = fread(p + *n, 1, cap - *n, f)) > 0)
		if ((*n += r) == cap && !(p = realloc(p, cap *= 2))) fail(path, "out of memory");
	if (ferror(f)) fail(path, "can't read it");
	fclose(f);
	return p;
}

static long long field(const char *h, int at, int n, int base) {
	char b[20] = {0};
	memcpy(b, h + at, n);
	return strtoll(b, NULL, base);
}

static void readar(char *d, int n) {
	Mem **end = &mem;
	char *names = NULL;
	if (n < 8 || memcmp(d, "!<arch>\n", 8)) fail(ar, "it isn't an archive");
	for (int at = 8; at + 60 <= n;) {
		char *h = d + at;
		int size = field(h, 48, 10, 10);
		at += 60;
		if (size < 0 || size > n - at || h[58] != '`') fail(ar, "this archive is damaged");
		char *data = d + at;
		at += size + (size & 1);
		// others' tables of symbols & of long names
		if (h[0] == '/' && h[1] == '/') { names = data; continue; }
		if (h[0] == '/' && (h[1] == ' ' || h[1] == 'S')) continue;
		Mem *m = get(sizeof *m);
		char *s = h;
		int l = 0;
		if (h[0] == '/') {
			if (!names) fail(ar, "this archive is damaged");
			for (s = names + field(h, 1, 15, 10); s[l] != '/' && s[l] != '\n'; l++) ;
		} else {
			for (l = 16; l && h[l - 1] == ' '; l--) ;
			if (l && h[l - 1] == '/') l--;
		}
		m->name = get(l + 1);
		memcpy(m->name, s, l);
		m->data = data;
		m->size = size;
		m->time = field(h, 16, 12, 10);
		m->uid = field(h, 28, 6, 10);
		m->gid = field(h, 34, 6, 10);
		m->mode = field(h, 40, 8, 8);
		*end = m;
		end = &m->next;
	}
}

static void writear(void) {
	FILE *f = fopen(ar, "wb");
	if (!f) fail(ar, "can't write it");
	fputs("!<arch>\n", f);
	int n = 0;
	for (Mem *m = mem; m; m = m->next) if (strlen(m->name) > 15) n += strlen(m->name) + 2;
	if (n) {
		fprintf(f, "%-48s%-10d`\n", "//", n);
		for (Mem *m = mem; m; m = m->next) if (strlen(m->name) > 15) fprintf(f, "%s/\n", m->name);
		if (n & 1) putc('\n', f);
	}
	n = 0;
	for (Mem *m = mem; m; m = m->next) {
		char name[20];
		if (strlen(m->name) > 15) { snprintf(name, sizeof name, "/%d", n); n += strlen(m->name) + 2; }
		else snprintf(name, sizeof name, "%s/", m->name);
		fprintf(f, "%-16s%-12lld%-6d%-6d%-8o%-10d`\n", name, m->time, m->uid % 1000000, m->gid % 1000000, m->mode, m->size);
		fwrite(m->data, 1, m->size, f);
		if (m->size & 1) putc('\n', f);
	}
	if (ferror(f) | fclose(f)) fail(ar, "can't write it");
}

static void fill(Mem *m, char *path) {
	struct stat st;
	if (stat(path, &st) || !(m->data = readall(path, &m->size))) fail(path, "can't read it");
	m->name = base(path);
	m->time = st.st_mtime;
	m->uid = st.st_uid;
	m->gid = st.st_gid;
	m->mode = st.st_mode;
}

static _Noreturn void usage(void) {
	fprintf(stderr, "usage: ar -d|-m|-p|-q|-r|-t|-x [-cCosTuv] [-a|-b|-i name] archive file..\n");
	exit(2);
}

int main(int argc, char **argv) {
	char op = 0, place = 0, *pos = NULL;
	bool create = false, keep = false, newer = false, times = false;
	int i = 1, st = 0;
	for (; i < argc; i++) {
		char *s = argv[i];
		if (!strcmp(s, "--")) { i++; break; }
		// the first may lack its -
		if (*s == '-' && s[1]) s++;
		else if (i > 1) break;
		for (; *s; s++) {
			if (strchr("dmpqrtx", *s)) { if (op && op != *s) usage(); op = *s; }
			else if (strchr("abi", *s)) place = *s;
			else if (*s == 'c') create = true;
			else if (*s == 'C') keep = true;
			else if (*s == 'o') times = true;
			else if (*s == 'u') newer = true;
			else if (*s == 'v') verbose = true;
			else if (*s != 's' && *s != 'T') usage();
		}
	}
	if (place) pos = i < argc ? base(argv[i++]) : NULL;
	if (!op || i >= argc || (place && !pos)) usage();
	ar = argv[i++];
	files = argv + i;
	nfile = argc - i;
	seen = get(nfile + 1);
	int n;
	char *d = readall(ar, &n);
	if (d) readar(d, n);
	else if (op != 'r' && op != 'q') fail(ar, "can't read it");
	else if (!create) fprintf(stderr, "ar: making %s\n", ar);

	if (op == 't' || op == 'p' || op == 'x') {
		for (Mem *m = mem; m; m = m->next) {
			if (!chosen(m->name)) continue;
			if (op == 't') {
				if (verbose) {
					char b[40];
					time_t t = m->time;
					strftime(b, sizeof b, "%b %e %H:%M %Y", localtime(&t));
					for (int j = 8; j >= 0; j--) putchar(m->mode >> j & 1 ? "xwr"[j % 3] : '-');
					printf(" %d/%d %d %s ", m->uid, m->gid, m->size, b);
				}
				puts(m->name);
			} else if (op == 'p') {
				if (verbose) printf("\n<%s>\n\n", m->name);
				fwrite(m->data, 1, m->size, stdout);
			} else {
				if (keep && !access(m->name, F_OK)) continue;
				if (verbose) printf("x - %s\n", m->name);
				FILE *f = fopen(m->name, "wb");
				if (!f) fail(m->name, "can't write it");
				fwrite(m->data, 1, m->size, f);
				if (ferror(f) | fclose(f)) fail(m->name, "can't write it");
				chmod(m->name, m->mode & 0777);
				if (times) {
					struct timespec u[2] = { { m->time, 0 }, { m->time, 0 } };
					utimensat(AT_FDCWD, m->name, u, 0);
				}
			}
		}
	} else if (op == 'd' || op == 'm') {
		// those taken out, in their order
		Mem *out = NULL, **end = &out, **p = &mem;
		while (*p) {
			Mem *m = *p;
			if (!nfile || !chosen(m->name)) { p = &m->next; continue; }
			if (verbose) printf("%c - %s\n", op, m->name);
			*p = m->next;
			m->next = NULL;
			*end = m;
			end = &m->next;
		}
		if (op == 'm') {
			for (p = &mem; *p && !(pos && !strcmp((*p)->name, pos)); p = &(*p)->next) ;
			if (pos && !*p) fail(pos, "it isn't in the archive");
			if (place == 'a') p = &(*p)->next;
			*end = *p;
			*p = out;
		}
		if (nfile) writear();
	} else {
		Mem **p = &mem;
		for (; *p && !(pos && !strcmp((*p)->name, pos)); p = &(*p)->next) ;
		if (pos && !*p) fail(pos, "it isn't in the archive");
		if (place == 'a') p = &(*p)->next;
		for (int j = 0; j < nfile; j++) {
			Mem *m = mem;
			while (op == 'r' && m && strcmp(m->name, base(files[j]))) m = m->next;
			if (op == 'r' && m) {
				struct stat s;
				if (newer && !stat(files[j], &s) && s.st_mtime <= m->time) continue;
				fill(m, files[j]);
				if (verbose) printf("r - %s\n", files[j]);
				continue;
			}
			m = get(sizeof *m);
			fill(m, files[j]);
			if (verbose) printf("a - %s\n", files[j]);
			m->next = *p;
			*p = m;
			p = &m->next;
		}
		writear();
		return 0;
	}
	for (int j = 0; j < nfile; j++)
		if (!seen[j]) { fprintf(stderr, "ar: %s isn't in %s\n", files[j], ar); st = 1; }
	if (fflush(stdout)) fail("stdout", "can't write it");
	return st;
}
