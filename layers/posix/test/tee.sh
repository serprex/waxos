printf 'hi\n' | ok 0 'hi\n' tee o1 o2
ok 0 'hi\nhi\n' cat o1 o2
printf 'more\n' | ok 0 'more\n' tee -a o1
ok 0 'hi\nmore\n' cat o1
printf 'x\n' | bad 1 'x\n' tee nodir/f
