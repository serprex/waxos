# the example in POSIX, then more
cat >file.c <<'X'
int i;
int f();
int g();
int h();
int
main(void)
{
    f();
    g();
    f();
}
int
f()
{
    i = h();
}
X
ok 0 '1 main: int(), <file.c 6>\n2     f: int(), <file.c 13>\n3         h: <>\n4         i: int, <file.c 1>\n5     g: <>\n' cflow -i x file.c
ok 0 '1 main: int(), <file.c 6>\n2     f: int(), <file.c 13>\n3         h: <>\n4     g: <>\n' cflow file.c
ok 0 '1 main: int(), <file.c 6>\n2     f: int(), <file.c 13>\n3     g: <>\n' cflow -d 2 -d 0 -d -1 file.c
ok 0 '1 f: int(), <file.c 13>\n2     main: int(), <file.c 6>\n3 g: <>\n4     main: 2\n5 h: <>\n6     f: 1\n' cflow -r file.c
# what c17 -E gave, objects, & programs in many files
ok 0 '' sh -c 'c17 -E file.c >f.i; c17 -c file.c'
ok 0 '1 main: int(), <file.c 6>\n2     f: int(), <file.c 13>\n3         h: <>\n4     g: <>\n' cflow f.i
ok 0 'main:\nf:\nh:\ni:\ng:\n' sh -c 'cflow -i x file.o | sed "s/^[0-9]* *//; s/ .*//" | grep -v "^__"'
echo 'int _z(void); static int f(void) { return 1; } int g(void) { return f() + _z(); } int h(void) { return 0; }' >g.c

ok 0 '1 main: int(), <file.c 6>\n2     f: int(), <file.c 13>\n3         h: int(), <g.c 1>\n4     g: int(), <g.c 1>\n5         f: int(), <g.c 1>\n' cflow file.c g.c
ok 0 '1 g: int(), <g.c 1>\n2     f: int(), <g.c 1>\n3     _z: <>\n4 h: int(), <g.c 1>\n' cflow -i _ g.c
# types, recursion, & names that hide others
cat >t.c <<'X'
#include "t.h"
typedef struct S { int n; char *s; } S;
static char *(*handler)(S *, int);
int count;
static char *dup(S *s, int n) { static int calls; calls++; return n ? dup(s, n - 1) : s->s; }
void (*pick(int which))(int) { return 0; }
int even(int n) { return n ? odd(n - 1) : 1; }
int odd(int n) { return n ? even(n - 1) : 0; }
int old(a, b) int a; char *b; { return a + *b; }
int main(void) {
	S s = { .n = N };
	handler = dup;
	for (int count = 0; count < 2; count++) old(count, s.s);
	switch (N) { case 1: { int (*old)(void) = 0; old(); } }
	return (int)sizeof(S) + count;
}
X
printf '#define N 1\nint odd(int);\n' >t.h
ok 0 '1 pick: void(*())(), <t.c 6>\n2 main: int(), <t.c 10>\n3     dup: char *(), <t.c 5>\n4         dup: 3\n5         calls: int, <t.c 5>\n6     old: int(), <t.c 9>\n7     handler: char *(*)(), <t.c 3>\n8     count: int, <t.c 4>\n9 even: int(), <t.c 7>\n10     odd: int(), <t.c 8>\n11         even: 9\n' cflow -i x t.c
# yacc & lex, whose own functions are left out
printf '%%{\nint yylex(void);\nvoid yyerror(const char *);\nstatic int help(int x) { return x; }\n%%}\n%%token A\n%%%%\ns: A { $$ = help($1); } ;\n%%%%\nint main(void) { return yyparse(); }\n' >g.y
ok 0 'main: int(), <g.y 10>\nyyparse: int(), <y.tab.c>\nhelp: int(), <g.y 4>\n' sh -c 'cflow g.y | sed "s/^[0-9]* *//; s/y.tab.c [0-9]*/y.tab.c/" | grep -E "^(main|yyparse|help)"'
printf '%%%%\na\t{ found(); }\n%%%%\nint found(void) { return 1; }\n' >l.l
ok 0 'found: int(), <l.l 4>\n' sh -c 'cflow l.l | sed "s/^[0-9]* *//" | grep found'
ok 0 '' sh -c 'mkdir "t d"; TMPDIR="t d" cflow g.y l.l >/dev/null; ls "t d"'
bad 2 '' cflow
bad 2 '' cflow -i q file.c
bad 1 '' cflow nosuch.c
bad 1 '' cflow t.h
head -c 200 file.o >cut.o
bad 1 '' cflow cut.o

