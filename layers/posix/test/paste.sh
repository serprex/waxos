printf '1\n2\n3\n' >a; printf 'x\ny\n' >b
ok 0 '1\tx\n2\ty\n3\t\n' paste a b
ok 0 '1,x\n2,y\n3,\n' paste -d , a b
ok 0 '1\t2\t3\nx\ty\n' paste -s a b
ok 0 '1+2-3\n' paste -s -d '+-' a
printf 'a\nb\nc\nd\n' | ok 0 'a\tb\nc\td\n' paste - -
ok 0 '1x\n2y\n3\n' paste -d '\0' a b
