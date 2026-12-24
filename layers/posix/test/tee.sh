printf 'hi\n' | ok 0 'hi\n' tee o1 o2
ok 0 'hi\nhi\n' cat o1 o2
printf 'more\n' | ok 0 'more\n' tee -a o1
ok 0 'hi\nmore\n' cat o1
printf 'x\n' | bad 1 'x\n' tee nodir/f
# -i goes on after an INT
# by a name of its own, as other tests run tee at the same time
cp /bin/tee killtee
ok 0 'a\nb\n' sh -c '(sleep 0.3; kill -INT $(ps -A -o pid= -o comm= | sed -n "s/^ *\([0-9]*\) .*killtee$/\1/p")) & (echo a; sleep 0.6; echo b) | ./killtee -i f'
