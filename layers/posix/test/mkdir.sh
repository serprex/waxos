ok 0 '' mkdir mkdir.a
ok 0 '' test -d mkdir.a
bad 1 '' mkdir mkdir.a
ok 0 '' mkdir -p mkdir.a mkdir.b/c/d
ok 0 '' test -d mkdir.b/c/d
bad 1 '' mkdir mkdir.x/y
ok 0 '' mkdir -m 700 mkdir.m
ok 0 '' mkdir -m u=rwx,g=rx,o= mkdir.n
filt='cut -c1-10'
ok 0 'drwx------\n' ls -ld mkdir.m
ok 0 'drwxr-x---\n' ls -ld mkdir.n
filt=
bad 2 '' mkdir -m zz mkdir.z
bad 2 '' mkdir
