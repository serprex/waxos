printf 'int far(void); static int quiet(void) { return far(); }\nint loud(void) { return quiet(); }\nint data = 9;\n' >o.c
ok 0 '' c17 -c o.c
ok 0 '' sh -c 'nm -t o o.o >a; nm -o o.o | cmp - a; nm -t x o.o >a; nm -x o.o | cmp - a; nm -ef o.o | cmp - a'
ok 0 'data D\nfar U\nloud T\nquiet t\n' sh -c 'nm -efP o.o | cut -d " " -f 1,2'
