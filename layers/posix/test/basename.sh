ok 0 'c\n' basename /a/b/c
ok 0 'c\n' basename /a/b/c/
ok 0 '/\n' basename ///
ok 0 'f\n' basename f.c .c
ok 0 '.c\n' basename .c .c
ok 0 'b\n' basename a/b x
bad 2 '' basename
ok 0 '-a\n' basename -- -a
ok 0 '-sh\n' basename -sh
