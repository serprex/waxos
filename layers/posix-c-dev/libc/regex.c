// regex.h. regex.wa does the work
#include "wax.h"
#include <regex.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int __re_comp(void *re, const char *p, int flags, int ext);
void __re_drop(void);
void __re_free(void *mem);
int __re_run(const regex_t *re, const char *s, int flags);
int __re_start(int group), __re_end(int group);
// re.wa's flags
enum { ICASE = 1, NEWLINE = 2, BYTES = 4, MINIMAL = 16, TEST = 16 };

// where to go when there's no memory
static _Thread_local jmp_buf full;
void *__re_more(size_t n) {
	void *p = malloc(n);
	if (!p) longjmp(full, 1);
	return p;
}

int regcomp(regex_t *restrict r, const char *restrict p, int fl) {
	if (setjmp(full)) { __re_drop(); return REG_ESPACE; }
	r->__flags = fl;
	r->__mem = NULL;
	memset(r->__lock, 0, sizeof r->__lock);
	return __re_comp(r, p, (fl & REG_ICASE ? ICASE : 0) | (fl & REG_NEWLINE ? NEWLINE : 0) | (fl & REG_MINIMAL ? MINIMAL : 0) | (__mbmax() == 1 ? BYTES : 0), fl & REG_EXTENDED);
}
// It works in the regex's own memory, so one at a time
int regexec(const regex_t *restrict r, const char *restrict s, size_t n, regmatch_t *restrict m, int fl) {
	Lock *l = (Lock *)r->__lock;
	int e;
	if (r->__flags & REG_NOSUB) n = 0;
	TAKE(l);
	if (setjmp(full)) e = REG_ESPACE;
	else e = __re_run(r, s, (fl & (REG_NOTBOL | REG_NOTEOL)) | (n ? 0 : TEST)) ? 0 : REG_NOMATCH;
	for (size_t i = 0; !e && i < n; i++) m[i] = (regmatch_t){ __re_start(i), __re_end(i) };
	GIVE(l);
	return e;
}
void regfree(regex_t *r) {
	if (r->__mem) __re_free(r->__mem);
	r->__mem = NULL;
}

size_t regerror(int e, const regex_t *restrict r, char *restrict b, size_t n) {
	static const char *const text[] = {
		"no error", "no match", "bad regex", "bad [. .] or [= =]", "unknown class in [ ]", "\\ at the end", "back-reference to no group",
		"no ] for [", "unmatched ( or )", "unmatched { or }", "bad { }", "range ends before it starts", "regex too big, or out of memory", "nothing to repeat"
	};
	(void)r;
	return snprintf(b, n, "%s", e >= 0 && e < (int)(sizeof text / sizeof *text) ? text[e] : "unknown error") + 1;
}
