mkdir -p pax.d/s pax.c
printf hello >pax.d/a
printf x >pax.d/s/b
ln -s a pax.d/l
L=dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
mkdir -p pax.long/$L
: >pax.long/$L/f
ok 0 '' pax -w -f pax.tar pax.d
ok 0 'pax.d\npax.d/a\npax.d/l\npax.d/s\npax.d/s/b\n' pax -f pax.tar
ok 0 'pax.d/s\npax.d/s/b\n' pax -f pax.tar pax.d/s
ok 0 'pax.d/a\n' pax -f pax.tar '*a'
ok 0 'pax.d\npax.d/a\npax.d/l\n' pax -c -f pax.tar pax.d/s
ok 0 '' pax -w -x cpio -f pax.cpio pax.d
ok 0 'pax.d\npax.d/a\npax.d/l\npax.d/s\npax.d/s/b\n' pax -f pax.cpio
ok 0 '' pax -rw pax.d pax.c
ok 0 'hello' cat pax.c/pax.d/a
ok 0 'a\n' readlink pax.c/pax.d/l
mv pax.d pax.orig
ok 0 '' pax -r -f pax.tar
ok 0 'hello' cat pax.d/a
ok 0 'a\n' readlink pax.d/l
ok 0 'x' cat pax.d/s/b
printf changed >pax.d/a
ok 0 '' pax -r -k -f pax.tar
ok 0 'changed' cat pax.d/a
ok 0 '' pax -r -f pax.tar pax.d/a
ok 0 'hello' cat pax.d/a
rm -r pax.d
ok 0 '' pax -r -f pax.cpio
ok 0 'hello' cat pax.d/a
ok 0 'a\n' readlink pax.d/l
printf 'pax.d/a\n' | ok 0 '' pax -w -f pax.one
ok 0 'pax.d/a\n' pax -f pax.one
ok 0 '' pax -w -a -f pax.one pax.d/s/b
ok 0 'pax.d/a\npax.d/s/b\n' pax -f pax.one
ok 0 '' pax -w -f pax.l pax.long
ok 0 "pax.long\npax.long/$L\npax.long/$L/f\n" pax -f pax.l
bad 1 '' pax -w -x ustar -f pax.u pax.long
bad 2 '' pax -w -x nosuch pax.d
bad 2 '' pax -s ,a,b, -f pax.tar
printf junk | bad 1 '' pax
