seq() { i=$1; while [ $i -le $2 ]; do echo $i; i=$((i + 1)); done; }
seq 1 12 >f12
ok 0 '1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n' head f12
ok 0 '1\n2\n' head -n 2 f12
ok 0 '1\n2\n' head -n2 f12
printf 'abc' >f3
ok 0 '==> f3 <==\nab\n==> f3 <==\nab' head -c 2 f3 f3
printf 'a\nb' | ok 0 'a\nb' head
bad 2 '' head -n x f12
bad 1 '' head nosuch
