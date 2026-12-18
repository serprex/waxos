seq() { i=$1; while [ $i -le $2 ]; do echo $i; i=$((i + 1)); done; }
seq 1 12 >f12
ok 0 '3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n' tail f12
ok 0 '11\n12\n' tail -n 2 f12
ok 0 '11\n12\n' tail -n -2 f12
ok 0 '11\n12\n' tail -n +11 f12
ok 0 '2\n' tail -c 2 f12
ok 0 '2\n' tail -c +26 f12
printf 'a\nb' | ok 0 'b' tail -n 1
printf 'a\nb\n' | ok 0 'a\nb\n' tail -n +0
printf 'a\nb\n' | ok 0 '' tail -n 0
bad 2 '' tail f12 f12
