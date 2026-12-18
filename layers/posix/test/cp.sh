printf hi >cp.a
x chmod 755 cp.a
ok 0 '' cp cp.a cp.b
ok 0 'hi' cat cp.b
filt='cut -c1-10'
ok 0 '-rwxr-xr-x\n' ls -l cp.b
filt=
bad 1 '' cp cp.a cp.a
mkdir cp.d
ok 0 '' cp cp.a cp.b cp.d
ok 0 'cp.a\ncp.b\n' ls cp.d
bad 1 '' cp cp.d cp.e
mkdir -p cp.s/t
printf x >cp.s/t/f
ln -s f cp.s/t/l
ok 0 '' cp -R cp.s cp.z
ok 0 'x' cat cp.z/t/f
ok 0 'f\n' readlink cp.z/t/l
ok 0 '' cp -R cp.s cp.s/t/in
ok 0 'cp.s/t/f\ncp.s/t/in/t/f\n' find cp.s -type f
x touch -t 200001010000 cp.a
ok 0 '' cp -p cp.a cp.p
filt='awk "{print \$1, \$6, \$7, \$8}"'
ok 0 '-rwxr-xr-x Jan 1 2000\n' ls -l cp.p
filt=
printf new >cp.n
printf 'n\n' | bad 0 '' cp -i cp.n cp.b
ok 0 'hi' cat cp.b
bad 1 '' cp nosuch cp.x
bad 1 '' cp cp.a cp.b nosuchdir
bad 2 '' cp cp.a
