printf 'hello\n' | ok 0 'HELLO\n' tr a-z A-Z
printf 'hello\n' | ok 0 'HELLO\n' tr '[:lower:]' '[:upper:]'
printf 'hello\n' | ok 0 'heo\n' tr -d l
printf 'aabbccd\n' | ok 0 'abcd\n' tr -s a-z
printf 'hello world\n' | ok 0 'hello\nworld\n' tr ' ' '\n'
printf 'abc123\n' | ok 0 '123' tr -cd '0-9'
printf 'abc\n' | ok 0 'xxx\n' tr abc '[x*]'
printf 'abcd\n' | ok 0 'xxyd\n' tr abc '[x*2]y'
printf 'abc\n' | ok 0 'xyy\n' tr abc xy
printf 'a\tb\n' | ok 0 'a b\n' tr '\11' ' '
printf 'a  b\n' | ok 0 'a_b\n' tr -s ' ' _
printf 'aXXbYY\n' | ok 0 'ab\n' tr -ds XY b
printf 'ab\n' | ok 0 'ab\n' tr '[=a=]' '[=a=]'
bad 2 '' tr
bad 2 '' tr a
bad 1 '' tr z-a x
