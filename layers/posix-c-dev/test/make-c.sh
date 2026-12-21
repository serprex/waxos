# make's rules for C, & nm & strip on what c17 gives
mkdir mc; cd mc
unset CC CFLAGS LDFLAGS YACC YFLAGS LEX LFLAGS AR ARFLAGS
cat >makefile <<'X'
.POSIX:
CFLAGS =
prog: main.o gram.o l.a(one.o) l.a(two.o)
	$(CC) -o $@ main.o gram.o l.a -l y
main.o: all.h
X
printf 'int one(void), two(void), yyparse(void);\n' >all.h
printf '#include "all.h"\n#include <stdio.h>\nint main(void) { return yyparse() || printf("%%d\\n", one() + two()) < 0; }\n' >main.c
printf 'int one(void) { return 1; }\n' >one.c
printf 'int k = 2;\nint zero[3];\nstatic int same(int n) { return n; }\nint two(void) { return same(k); }\n' >two.c
printf '%%{\nint yylex(void) { return 0; }\nvoid yyerror(const char *s) {}\n%%}\n%%%%\nall: ;\n' >gram.y
filt="sed '/^ar/d; /^a - /d'"
bad 0 'c17  -c main.c\nyacc  gram.y\nc17  -c y.tab.c\nrm -f y.tab.c\nmv y.tab.o gram.o\nc17 -c  one.c\nrm -f one.o\nc17 -c  two.c\nrm -f two.o\nc17 -o prog main.o gram.o l.a -l y\n' make
filt=
ok 0 '3\n' ./prog
ok 0 'make: prog is up to date\n' make
touch -d 2100-01-01T00:00:00 all.h
ok 0 'c17  -c main.c\nc17 -o prog main.o gram.o l.a -l y\n' make -n
ok 0 'l.a[two.o]:\nk D 0 4\nsame t 0 4\ntwo T 1 9\nzero B 4 c\n' sh -c 'nm -P l.a | sed "1,/two.o/{/two.o/!d;}"'
# strip gives what c17 -s does
ok 0 '' c17 -s -o small main.o gram.o l.a -l y
ok 0 '' strip prog l.a
ok 0 '' cmp prog small
ok 0 '' c17 -o again main.o gram.o l.a -l y
ok 0 '3\n' ./again
# called in 2 ways, so imported twice
printf 'int far(); int near(void) { return far(1) + far(2.0); }\n' >far.c
ok 0 '' c17 -c far.c
ok 0 'far U 0 0\n' nm -Pu far.o
cat counts >>../counts; cd ..
