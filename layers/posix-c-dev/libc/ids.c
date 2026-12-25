// Users & groups, from /etc/passwd & /etc/group
#include "wax.h"
#include <pwd.h>
#include <grp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// One of the two files, & the line of it that's in use. Only the _r functions have to be safe with threads
typedef struct { const char *path; int nf; FILE *f; char *line; size_t cap; } Db;
static Db users = { "/etc/passwd", 7 }, groups = { "/etc/group", 4 };

// Reads the next valid line, & points f to its fields. Gives how long the line is, or 0 at the end
static int next(Db *d, FILE *in, char **f) {
	ssize_t n;
	while ((n = getline(&d->line, &d->cap, in)) > 0) {
		char *p = d->line, *e;
		int i = 0;
		if (p[n - 1] == '\n') p[--n] = 0;
		for (; i < d->nf; i++) {
			f[i] = p;
			e = strchr(p, ':');
			if (!e) break;
			if (i < d->nf - 1) *e = 0;
			p = e + 1;
		}
		if (i >= d->nf - 1 && *f[0] && *f[2]) return n + 1;
	}
	return 0;
}
// Finds a line by name, or by id when that's NULL. As next, but -1 is an error
static int find(Db *d, const char *name, int id, char **f) {
	FILE *in = fopen(d->path, "re");
	if (!in) return errno == ENOENT ? 0 : -1;
	int n, e;
	errno = 0;
	while ((n = next(d, in, f)))
		if (name ? !strcmp(f[0], name) : (int)strtoul(f[2], NULL, 10) == id) break;
	e = errno;
	if (!n && ferror(in)) n = -1;
	fclose(in);
	errno = e;
	return n;
}
// The same from where the last one ended
static int step(Db *d, char **f) {
	if (!d->f && !(d->f = fopen(d->path, "re"))) return 0;
	return next(d, d->f, f);
}
static void end(Db *d) {
	if (d->f) fclose(d->f);
	d->f = NULL;
}
// Copies the line that f is in to b
static void copy(Db *d, char **f, char *b, int n) {
	memcpy(b, d->line, n);
	for (int i = 0; i < d->nf; i++) f[i] = b + (f[i] - d->line);
}

static void user(struct passwd *p, char **f) {
	*p = (struct passwd){ f[0], f[1], strtoul(f[2], NULL, 10), strtoul(f[3], NULL, 10), f[4], f[5], f[6] };
}
static struct passwd *user1(int n, char **f) {
	static struct passwd p;
	if (n <= 0) return NULL;
	user(&p, f);
	return &p;
}
struct passwd *getpwnam(const char *s) { char *f[7]; return user1(find(&users, s, 0, f), f); }
struct passwd *getpwuid(uid_t u) { char *f[7]; return user1(find(&users, NULL, u, f), f); }
struct passwd *getpwent(void) { char *f[7]; return user1(step(&users, f), f); }
void setpwent(void) { end(&users); }
void endpwent(void) { end(&users); }
static int user2(const char *s, int id, struct passwd *p, char *b, size_t size, struct passwd **r) {
	char *f[7];
	LOCK(L_IDS);
	int n = find(&users, s, id, f), e = n < 0 ? errno : n && (size_t)n > size ? ERANGE : 0;
	*r = NULL;
	if (n && !e) {
		copy(&users, f, b, n);
		user(p, f);
		*r = p;
	}
	UNLOCK(L_IDS);
	return e;
}
int getpwnam_r(const char *s, struct passwd *p, char *b, size_t n, struct passwd **r) { return user2(s, 0, p, b, n, r); }
int getpwuid_r(uid_t u, struct passwd *p, char *b, size_t n, struct passwd **r) { return user2(NULL, u, p, b, n, r); }

// How many pointers the members in s need, with the NULL
static int members(const char *s) {
	int n = 2;
	for (; *s; s++) n += *s == ',';
	return n;
}
static void group(struct group *g, char **f, char **mem) {
	int n = 0;
	char *save, *s = strtok_r(f[3], ",", &save);
	for (; s; s = strtok_r(NULL, ",", &save)) mem[n++] = s;
	mem[n] = NULL;
	*g = (struct group){ f[0], f[1], strtoul(f[2], NULL, 10), mem };
}
static struct group *group1(int n, char **f) {
	static struct group g;
	static char **mem;
	if (n <= 0) return NULL;
	char **m = realloc(mem, members(f[3]) * sizeof *m);
	if (!m) return NULL;
	mem = m;
	group(&g, f, mem);
	return &g;
}
struct group *getgrnam(const char *s) { char *f[4]; return group1(find(&groups, s, 0, f), f); }
struct group *getgrgid(gid_t u) { char *f[4]; return group1(find(&groups, NULL, u, f), f); }
struct group *getgrent(void) { char *f[4]; return group1(step(&groups, f), f); }
void setgrent(void) { end(&groups); }
void endgrent(void) { end(&groups); }
static int group2(const char *s, int id, struct group *g, char *b, size_t size, struct group **r) {
	char *f[4];
	LOCK(L_IDS);
	int n = find(&groups, s, id, f), e = n < 0 ? errno : 0;
	*r = NULL;
	if (n > 0) {
		// the members' pointers go first
		size_t skip = -(uintptr_t)b & 3, m = skip + members(f[3]) * sizeof(char *);
		if (m + n > size) e = ERANGE;
		else {
			copy(&groups, f, b + m, n);
			group(g, f, (char **)(b + skip));
			*r = g;
		}
	}
	UNLOCK(L_IDS);
	return e;
}
int getgrnam_r(const char *s, struct group *g, char *b, size_t n, struct group **r) { return group2(s, 0, g, b, n, r); }
int getgrgid_r(gid_t u, struct group *g, char *b, size_t n, struct group **r) { return group2(NULL, u, g, b, n, r); }
