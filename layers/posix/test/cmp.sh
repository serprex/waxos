printf 'abc\nde\n' >a; printf 'abc\nxe\n' >b; printf 'abc' >c
ok 0 '' cmp a a
ok 1 'a b differ: char 5, line 2\n' cmp a b
ok 1 '5 144 170\n' cmp -l a b
ok 1 '' cmp -s a b
bad 1 '' cmp a c
printf 'abc\nde\n' | ok 0 '' cmp - a
bad 2 '' cmp a
bad 2 '' cmp a nosuch
printf 'a line\nanother line, longer\nxyz\n' >l1
printf 'a line\nanother line, longer\nxYz\nmore\n' >l2
ok 1 'l1 l2 differ: char 30, line 3\n' cmp l1 l2
bad 1 '30 171 131\n' cmp -l l1 l2
