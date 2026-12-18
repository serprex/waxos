printf 'abc\nA.c\nxyz\n(a)\n' >g.txt
ok 0 'abc\nA.c\n' grep -i 'a.c' g.txt
ok 0 'A.c\n' grep 'A\.c' g.txt
ok 0 '2\n' grep -c 'b*c$' g.txt
ok 0 'xyz\n(a)\n' grep -E 'x|\(a' g.txt
ok 0 '(a)\n' grep '(a)' g.txt
ok 0 'g.txt:xyz\ng.txt:(a)\n(standard input):xyz\n(standard input):(a)\n' grep -F -x -e xyz -e '(a)' g.txt - <g.txt
ok 0 '2:A.c\n3:xyz\n4:(a)\n' grep -n -v '^a' g.txt
ok 1 '' grep -q zzz g.txt
ok 0 'abc\n' grep 'ab\{1,2\}c' g.txt
ok 0 'abc\nxyz\n' grep '[[:lower:]]\{3\}' g.txt
ok 0 'xyz\n' grep -e 'q
xy' g.txt
ok 0 'g.txt\n(standard input)\n' grep -l abc g.txt - <g.txt
ok 0 '4\n' grep -c '' g.txt
ok 0 'A.c\n' grep -x 'A.c' g.txt
bad 2 '' grep x nonexist
ok 2 '' grep -s x nonexist
bad 0 '' grep -q abc nonexist g.txt
bad 2 '' grep '\(a\)\1' g.txt
printf 'abc\n' >pats
ok 0 'abc\n' grep -f pats g.txt
