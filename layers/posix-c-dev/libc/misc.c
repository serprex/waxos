#include "wax.h"
#include <locale.h>
#include <fenv.h>
#include <libgen.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// C & C.UTF-8 are the same here, as text is always UTF-8
char *setlocale(int c, const char *l) {
	if (c < 0 || c > LC_TIME) return NULL;
	if (!l || !*l || !strcmp(l, "C") || !strcmp(l, "POSIX") || !strcmp(l, "C.UTF-8")) return "C";
	return NULL;
}
struct lconv *localeconv(void) {
	static struct lconv l = {
		".", "", "", "", "", "", "", "", "", "", 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127, 127
	};
	return &l;
}

// wasm only rounds to nearest & keeps no flags
int feclearexcept(int e) { (void)e; return 0; }
int fegetexceptflag(fexcept_t *f, int e) { (void)e; *f = 0; return 0; }
int feraiseexcept(int e) { return e != 0; }
int fesetexceptflag(const fexcept_t *f, int e) { (void)f; return e != 0; }
int fetestexcept(int e) { (void)e; return 0; }
int fegetround(void) { return FE_TONEAREST; }
int fesetround(int r) { return r != FE_TONEAREST; }
int fegetenv(fenv_t *e) { *e = 0; return 0; }
int feholdexcept(fenv_t *e) { *e = 0; return 0; }
int fesetenv(const fenv_t *e) { (void)e; return 0; }
int feupdateenv(const fenv_t *e) { (void)e; return 0; }

char *basename(char *p) {
	if (!p || !*p) return ".";
	char *e = p + strlen(p) - 1;
	while (e > p && *e == '/') *e-- = 0;
	if (e == p) return p;
	char *s = strrchr(p, '/');
	return s ? s + 1 : p;
}
char *dirname(char *p) {
	if (!p || !*p) return ".";
	char *e = p + strlen(p);
	while (e > p && e[-1] == '/') e--;
	while (e > p && e[-1] != '/') e--;
	if (e == p) return *p == '/' ? "/" : ".";
	while (e > p && e[-1] == '/') e--;
	if (e == p) return "/";
	*e = 0;
	return p;
}

_Noreturn void __assert(const char *e, const char *f, int l, const char *fn) {
	fflush(stdout);
	fprintf(stderr, "%s:%d: %s: assertion failed: %s\n", f, l, fn, e);
	abort();
}
