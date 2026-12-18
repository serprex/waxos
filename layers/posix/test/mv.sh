printf a >mv.a
ok 0 '' mv mv.a mv.b
ok 1 '' test -e mv.a
ok 0 'a' cat mv.b
mkdir mv.d mv.e
: >mv.f
ok 0 '' mv mv.b mv.d
ok 0 'a' cat mv.d/mv.b
bad 1 '' mv mv.d/mv.b mv.d/mv.b
bad 1 '' mv nosuch mv.c
bad 1 '' mv mv.e mv.f
ok 0 '' mv mv.e mv.d
ok 0 '' test -d mv.d/mv.e
printf 'n\n' | bad 0 '' mv -i mv.f mv.d/mv.b
ok 0 'a' cat mv.d/mv.b
ok 0 '' mv -f mv.f mv.d/mv.b
ok 0 '' cat mv.d/mv.b
bad 1 '' mv mv.d mv.d/mv.e
bad 2 '' mv mv.d
