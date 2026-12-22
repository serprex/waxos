printf 'a@(#)one"b@@(#)two\\n@(#)three>\n@(@(#)four\n' >w.a
ok 0 'w.a:\n\tone\n\ttwo\n\tthree\n\tfour\n' what w.a
ok 0 'w.a:\n\tone\n' what -s w.a
printf '\0@(#)x\0y@(#)end' >w.b
ok 0 'w.a:\n\tone\nw.b:\n\tx\n' what -s w.a w.b
ok 0 'w.b:\n\tx\n\tend\n' what w.b
printf 'none\n' >w.c
ok 1 'w.c:\n' what w.c
bad 1 '' what nosuch
bad 2 '' what
