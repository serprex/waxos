: >ln.a
ok 0 '' ln ln.a ln.b
filt='awk "{print \$2}"'
ok 0 '2\n' ls -l ln.a
filt=
bad 1 '' ln ln.a ln.b
ok 0 '' ln -s ln.a ln.s
ok 0 'ln.a\n' readlink ln.s
bad 1 '' ln -s other ln.s
ok 0 '' ln -sf other ln.s
ok 0 'other\n' readlink ln.s
bad 1 '' ln -f ln.a ln.a
mkdir ln.d
ok 0 '' ln ln.a ln.b ln.d
ok 0 'ln.a\nln.b\n' ls ln.d
bad 1 '' ln ln.a ln.b nosuchdir
bad 2 '' ln ln.a
