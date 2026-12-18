# the spec's format is "%d %d %d %s\n", with no padding
printf 'one two\nthree\n' | ok 0 '2 3 14\n' wc
printf 'one two\nthree\n' >f
ok 0 '2 f\n' wc -l f
ok 0 '2 3 f\n2 3 f\n4 6 total\n' wc -wl f f
printf '\303\251a\n' | ok 0 '3\n' wc -m
printf '\303\251a\n' | ok 0 '4\n' wc -c
printf 'x' | ok 0 '0\n' wc -l
bad 1 '' wc nosuch
# past 16 bytes, where a word & a character go over the 16th
printf 'one two\tthree four\n\n five  \303\251\303\251\303\251 seven' | ok 0 '2 7 39\n' wc
printf 'one two thr fou\303\251 five\n' | ok 0 '22\n' wc -m
