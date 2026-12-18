printf '1\n2\n3\n4\n5\n' >in
ok 0 '' split -l 2 in
ok 0 '1\n2\n3\n4\n5\n' cat xaa xab xac
ok 0 '3\n4\n' cat xab
ok 0 '' split -b 4 -a 1 in p
ok 0 '3\n4\n' cat pb
printf 'abc' | ok 0 '' split -b 1 - s
ok 0 'b' cat sab
awk 'BEGIN { for (i = 0; i < 27; i++) print i }' | bad 1 '' split -l 1 -a 1 - q
