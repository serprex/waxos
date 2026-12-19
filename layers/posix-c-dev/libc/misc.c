#include "wax.h"
#include <locale.h>
#include <fenv.h>
#include <libgen.h>
#include <endian.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// How long l's characters can be, or 0 if there's no such locale. "" is what the environment has for category c
static int mbmax(int c, const char *l) {
	static const char vars[][12] = { "LC_ALL", "LC_COLLATE", "LC_CTYPE", "LC_MESSAGES", "LC_MONETARY", "LC_NUMERIC", "LC_TIME", "LANG" };
	if (!*l && (!(l = getenv(vars[0])) || !*l) && (!(l = getenv(vars[c])) || !*l) && (!(l = getenv(vars[7])) || !*l)) l = "C";
	return !strcmp(l, "C") || !strcmp(l, "POSIX") ? 1 : !strcmp(l, "C.UTF-8") ? 4 : 0;
}
// C & C.UTF-8 differ only in LC_CTYPE, so it's the only one kept. The others are always C
char *setlocale(int c, const char *l) {
	if (c < 0 || c > LC_TIME) return NULL;
	if (l) {
		// all or none are set
		for (int i = c ? c : 1; i <= (c ? c : LC_TIME); i++) if (!mbmax(i, l)) return NULL;
		if (!c || c == LC_CTYPE) __mbmax = mbmax(LC_CTYPE, l);
	}
	return (!c || c == LC_CTYPE) && __mbmax > 1 ? "C.UTF-8" : "C";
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

uint16_t __swap16(uint16_t v) { return v << 8 | v >> 8; }
uint32_t __swap32(uint32_t v) {
	return __asm__(uint32_t, "i32.const 24 i32.rotl", v & 0xff00ff) | __asm__(uint32_t, "i32.const 8 i32.rotl", v) & 0xff00ff;
}
uint64_t __swap64(uint64_t v) {
	return __asm__(uint64_t, "i64.const 56 i64.rotl", v & 0xff000000ff) | __asm__(uint64_t, "i64.const 40 i64.rotl", v & 0xff000000ff00)
		| __asm__(uint64_t, "i64.const 24 i64.rotl", v) & 0xff000000ff00 | __asm__(uint64_t, "i64.const 8 i64.rotl", v) & 0xff000000ff;
}
