# the spec's format is "%d %d %d %s\n", with no padding
printf 'one two\nthree\n' | ok 0 '2 3 14\n' wc
printf 'one two\nthree\n' >f
ok 0 '2 f\n' wc -l f
ok 0 '2 3 f\n2 3 f\n4 6 total\n' wc -wl f f
printf '\303\251a\n' | ok 0 '3\n' wc -m
printf '\303\251a\n' | ok 0 '4\n' wc -c
printf 'x' | ok 0 '0\n' wc -l
bad 1 '' wc nosuch
