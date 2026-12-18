printf 'abc\nde\n' >a; printf 'abc\nxe\n' >b; printf 'abc' >c
ok 0 '' cmp a a
ok 1 'a b differ: char 5, line 2\n' cmp a b
ok 1 '5 144 170\n' cmp -l a b
ok 1 '' cmp -s a b
bad 1 '' cmp a c
printf 'abc\nde\n' | ok 0 '' cmp - a
bad 2 '' cmp a
bad 2 '' cmp a nosuch
