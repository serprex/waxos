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
echo 'int _z(void); static int f(void) { return 1; } int g(void) { return f() + _z(); } int h(void) { return 0; }' >g.c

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
ok 0 't.c\n\nSYMBOL  FILE FUNCTION LINE\nN       t.c  main     11 14\nN       t.h  -        *1\nS       t.c  -        *2\nS       t.c  dup      5\nS       t.c  main     11 15\n' sh -c 'cxref t.c | head -n 8'
ok 0 'a       t.c  old      *9\nb       t.c  old      *9\ncalls   t.c  dup      *5\ncount   t.c  -        *4\ncount   t.c  main     *13 15\ndup     t.c  -        *5\ndup     t.c  dup      5\ndup     t.c  main     12\neven    t.c  -        *7\neven    t.c  odd      8\nhandler t.c  -        *3\nhandler t.c  main     12\nmain    t.c  -        *10\nn       t.c  dup      *5\nn       t.c  even     *7\nn       t.c  odd      *8\nodd     t.c  -        *8\nodd     t.c  even     7\nodd     t.h  -        *2\nold     t.c  -        *9\nold     t.c  main     13 *14\npick    t.c  -        *6\ns       t.c  dup      *5\ns       t.c  main     *11 13\nwhich   t.c  pick     *6\n' sh -c 'cxref t.c | tail -n +9'
ok 0 'SYMBOL FILE   FUNCTION LINE\nf      file.c -        *2 *13\nf      file.c main     8 10\nf      g.c    -        *1\nf      g.c    g        1\n' sh -c 'cxref -c file.c g.c | grep -E "^(SYMBOL|f)"'
ok 0 'file.c\n\n\ng.c\n\n' sh -c 'cxref file.c g.c | grep -Ev "^[SA-Za-z_]+ "'
ok 0 '' cxref -s -o xr file.c
ok 0 'SYMBOL FILE   FUNCTION LINE\n' head -n 1 xr
awk 'BEGIN { print "int v; void f(void) {"; for (i = 0; i < 40; i++) print "v++;"; print "}" }' >w.c
cat >wide.sh <<'X'
for w in 60 50; do
	cxref -w $w w.c | awk -v w=$w '{ if (length($0) > m) m = length($0) } END { print (w == 60 ? m > 55 && m <= 60 : m > 75 && m <= 80) ? "right" : m }'
done
X
ok 0 'right\nright\n' sh wide.sh
bad 1 '' cxref nosuch.c
bad 1 '' cxref t.h
bad 2 '' cxref -q t.c
bad 2 '' cxref
