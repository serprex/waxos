# regex.h. What patterns match is tested in the posix layer, with test/re.sh
cat >t.c <<'X'
#include <locale.h>
#include <regex.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static regmatch_t m[10];
static int r(const char *p, const char *s, int cf, int ef) {
	regex_t re;
	int e = regcomp(&re, p, cf);
	if (e) return -e;
	memset(m, 'x', sizeof m);
	e = regexec(&re, s, 10, m, ef);
	regfree(&re);
	return !e;
}
#define M(i, a, b) (m[i].rm_so == a && m[i].rm_eo == b)
int main(void) {
	T(r("b\\(.\\)", "abcd", 0, 0) == 1 && M(0, 1, 3) && M(1, 2, 3) && M(2, -1, -1) && M(9, -1, -1));
	T(r("(a|ab)(c|bcd)(d*)", "abcd", REG_EXTENDED, 0) == 1 && M(0, 0, 4) && M(1, 0, 2) && M(2, 2, 3) && M(3, 3, 4));
	T(r("B", "abc", REG_ICASE, 0) == 1 && !r("B", "abc", 0, 0) && M(0, 0x78787878, 0x78787878));
	T(!r("^a", "a", 0, REG_NOTBOL) && !r("a$", "a", 0, REG_NOTEOL) && r("a$", "b\na\nc", REG_NEWLINE, REG_NOTEOL) == 1 && M(0, 2, 3));
	T(r("a.b", "a\nb", 0, 0) == 1 && !r("a.b", "a\nb", REG_NEWLINE, 0) && !r("a[^x]b", "a\nb", REG_NEWLINE, 0));
	T(r("[a", "", 0, 0) == -REG_EBRACK && r("\\(a", "", 0, 0) == -REG_EPAREN && r("a\\{2,1\\}", "", 0, 0) == -REG_BADBR && r("[b-a]", "", 0, 0) == -REG_ERANGE);
	T(r("[[:no:]]", "", 0, 0) == -REG_ECTYPE && r("a\\", "", 0, 0) == -REG_EESCAPE && r("\\1", "", 0, 0) == -REG_ESUBREG && r("[[.ab.]]", "", 0, 0) == -REG_ECOLLATE);
	T(r("((((a{100}){100}){100}){100})", "", REG_EXTENDED, 0) == -REG_ESPACE);
	T(r("a*", "aaa", REG_EXTENDED | REG_MINIMAL, 0) == 1 && M(0, 0, 0) && r("a*?", "aaa", REG_EXTENDED | REG_MINIMAL, 0) == 1 && M(0, 0, 3) && r("<.+>", "<a><b>", REG_EXTENDED | REG_MINIMAL, 0) == 1 && M(0, 0, 3));
	T(r("(a{1,3})(a?)", "aaa", REG_EXTENDED | REG_MINIMAL, 0) == 1 && M(1, 0, 1) && M(2, 1, 1) && r("<.*>", "<a><b>", REG_MINIMAL, 0) == 1 && M(0, 0, 6));
	// bytes, then characters
	T(r("^.$", "é", 0, 0) == 0 && r("^..$", "é", 0, 0) == 1);
	setlocale(LC_ALL, "C.UTF-8");
	T(r("^.$", "é", 0, 0) == 1 && r("[[:upper:]]", "aÉ", 0, 0) == 1 && M(0, 1, 3));
	// some at once, & with much to keep track of
	regex_t a, b;
	T(!regcomp(&a, "(x+)(y+)*", REG_EXTENDED) && a.re_nsub == 2 && !regcomp(&b, "\\(.*\\)-\\1$", 0) && b.re_nsub == 1);
	int n = 100001;
	char *s = malloc(n + 1);
	memset(s, 'x', n);
	s[n / 2] = '-';
	s[n] = 0;
	T(!regexec(&a, s + n / 2, 3, m, 0) && M(0, 1, n / 2 + 1) && M(1, 1, n / 2 + 1) && M(2, -1, -1));
	T(!regexec(&b, "ab-ab", 2, m, 0) && M(1, 0, 2) && regexec(&b, "ab-ac", 2, m, 0) == REG_NOMATCH);
	regfree(&a);
	regfree(&b);
	for (int i = 0; i < 20000; i++) T(r("a[bc]*d", "xabcbcd", 0, 0) == 1);
	T(!regcomp(&a, "(a)", REG_EXTENDED | REG_NOSUB) && !regexec(&a, "a", 3, NULL, 0));
	regfree(&a);
	char e[5];
	T(regerror(REG_NOMATCH, &a, NULL, 0) == 9 && regerror(REG_NOMATCH, NULL, e, 5) == 9 && !strcmp(e, "no m"));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
printf '#include <regex.h>\n#include <regex.h>\nint main(void) { return 0; }\n' >h.c
ok 0 '' c17 -c h.c
