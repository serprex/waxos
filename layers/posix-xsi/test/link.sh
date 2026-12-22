: >link.a
ok 0 '' link link.a link.b
filt='awk "{print \$2}"'
ok 0 '2\n' ls -l link.b
filt=
bad 1 '' link link.a link.b
bad 1 '' link nosuch link.c
bad 2 '' link link.a
