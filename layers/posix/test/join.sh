printf 'a 1\nb 2\nc 3\n' >x; printf 'a x\nc y\nd z\n' >y
ok 0 'a 1 x\nc 3 y\n' join x y
ok 0 'a 1 x\nb 2\nc 3 y\n' join -a 1 x y
ok 0 'b 2\n' join -v 1 x y
ok 0 'd z\n' join -v 2 x y
ok 0 'x a\ny c\n' join -o 2.2,0 x y
ok 0 '1 x\n2 -\n3 y\n' join -a 1 -e - -o 1.2,2.2 x y
printf 'a:1\nb:2\n' >p; printf 'a:q\na:r\n' >q
ok 0 'a:1:q\na:1:r\n' join -t : p q
printf '1 a\n2 b\n' >r
bad 2 '' join x
