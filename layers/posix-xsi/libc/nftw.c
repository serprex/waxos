// nftw. It reads all of a dir's names before it goes on, so one fd is enough
#include <ftw.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef int (*Fn)(const char *, const struct stat *, int, struct FTW *);
// the dirs we're in
struct up { struct up *up; dev_t dev; ino_t ino; };
static Fn fn;
static int flags;
static dev_t dev;
// with FTW_CHDIR paths are no longer from where we are, so each has the first dir before it
static char *cwd;

static int ours(void) { return cwd ? chdir(cwd) : 0; }

// Goes to the dir that path's name at base is in
static int enter(const char *path, int base) {
	if (!cwd) return 0;
	if (ours()) return -1;
	if (!base) return 0;
	char *d = malloc(base + 1);
	if (!d) return -1;
	memcpy(d, path, base);
	d[base] = 0;
	int r = chdir(d);
	free(d);
	return r;
}
static int tell(const char *path, const struct stat *st, int type, int base, int level) {
	struct FTW w = { base, level };
	if (enter(path, base)) return -1;
	int r = fn(path, st, type, &w), e = errno;
	if (ours()) return -1;
	errno = e;
	return r;
}
static int walk(const char *path, int base, int level, struct up *up) {
	struct stat st;
	int type, r = 0;
	if (!(flags & FTW_PHYS) && !stat(path, &st)) type = FTW_F;
	else {
		if (!(flags & FTW_PHYS) && errno != ENOENT && errno != EACCES) return -1;
		int denied = errno == EACCES;
		if (lstat(path, &st)) {
			if (errno != EACCES) return -1;
			type = FTW_NS;
		} else type = !S_ISLNK(st.st_mode) ? denied && !(flags & FTW_PHYS) ? FTW_NS : FTW_F : flags & FTW_PHYS ? FTW_SL : FTW_SLN;
	}
	if (type == FTW_NS) return tell(path, &st, type, base, level);
	if (!level) {
		// only the root can fail for a link to nothing
		if (type == FTW_SLN) { errno = ENOENT; return -1; }
		dev = st.st_dev;
	}
	if (flags & FTW_MOUNT && st.st_dev != dev) return 0;
	if (!S_ISDIR(st.st_mode)) return tell(path, &st, type, base, level);
	if (st.st_dev != dev) return tell(path, &st, FTW_D, base, level);
	for (struct up *p = up; p; p = p->up)
		if (p->dev == st.st_dev && p->ino == st.st_ino) return flags & FTW_DEPTH ? 0 : tell(path, &st, FTW_D, base, level);

	DIR *d = opendir(path);
	if (!d) return errno == EACCES ? tell(path, &st, FTW_DNR, base, level) : -1;
	// the names, each after the full path to it
	size_t n = strlen(path), used = 0, cap = 0;
	char *names = NULL, *full = NULL;
	struct dirent *e;
	while (errno = 0, (e = readdir(d))) {
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
		size_t l = strlen(e->d_name) + 1;
		if (used + l > cap) {
			char *t = realloc(names, cap = (used + l) * 2);
			if (!t) { r = -1; break; }
			names = t;
		}
		memcpy(names + used, e->d_name, l);
		used += l;
	}
	if (errno) r = -1;
	int er = errno;
	closedir(d);
	errno = er;
	if (!r && !(flags & FTW_DEPTH)) r = tell(path, &st, FTW_D, base, level);
	if (!r && !(full = malloc(n + 258))) r = -1;
	if (!r) {
		struct up me = { up, st.st_dev, st.st_ino };
		memcpy(full, path, n);
		if (n && full[n - 1] != '/') full[n++] = '/';
		for (size_t i = 0; i < used && !r; i += strlen(names + i) + 1) {
			strcpy(full + n, names + i);
			// it may be gone since
			struct stat s;
			if (lstat(full, &s) && errno == ENOENT) continue;
			r = walk(full, n, level + 1, &me);
		}
	}
	er = errno;
	free(names);
	free(full);
	errno = er;
	if (!r && flags & FTW_DEPTH) r = tell(path, &st, FTW_DP, base, level);
	return r;
}
int nftw(const char *path, Fn f, int fds, int fl) {
	(void)fds;
	size_t n = strlen(path);
	if (!n) { errno = ENOENT; return -1; }
	// the name starts after the last / that isn't at the end
	while (n > 1 && path[n - 1] == '/') n--;
	while (n && path[n - 1] != '/') n--;
	if (!path[n]) n = 0;
	fn = f;
	flags = fl;
	cwd = NULL;
	if (fl & FTW_CHDIR && !(cwd = getcwd(NULL, 0))) return -1;
	int r = walk(path, n, 0, NULL), e = errno;
	free(cwd);
	errno = e;
	return r;
}
