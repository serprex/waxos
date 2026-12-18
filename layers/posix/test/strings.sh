printf 'ab\0hello\1\2world!\nxyz' | ok 0 'hello\nworld!\n' strings
printf 'ab\0hello\1' | ok 0 'ab\nhello\n' strings -n 2
printf 'ab\0hello\1' | ok 0 '3 hello\n' strings -t d
printf 'ab\0\0\0\0\0\0\0\0\0hello' | ok 0 'b hello\n' strings -t x
bad 2 '' strings -t q
