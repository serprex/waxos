printf 'hello world' | bad 0 'hello world' dd
printf 'hello world' | bad 0 'HELLO WORLD' dd conv=ucase
printf 'hello world' | bad 0 'lo w' dd bs=1 skip=3 count=4
printf 'abcd' | bad 0 'badc' dd conv=swab
printf 'ab\ncdefg\n' | bad 0 'ab  cdef' dd cbs=4 conv=block
printf 'ab  cdef' | bad 0 'ab\ncdef\n' dd cbs=4 conv=unblock
printf 'abc' | bad 0 'abc\0\0' dd bs=5 conv=sync
printf 'hello' | bad 0 '' dd of=o bs=2
ok 0 'hello' cat o
bad 2 '' dd foo=1
bad 2 '' dd conv=ebcdic
