printf 'abc\n' | ok 0 '0000000 061141 005143\n0000004\n' od
printf 'abc\n' | ok 0 '0000000   a   b   c  \\n\n0000004\n' od -c
printf 'abc\n' | ok 0 '0000000 61 62 63 0a\n0000004\n' od -t x1
printf 'abc\n' | ok 0 '0000000   a   b   c  nl\n0000004\n' od -t a
printf ' ~\177\240' | ok 0 '0000000  sp   ~ del  sp\n0000004\n' od -t a
printf '\0\1\377' | ok 0 '0000000  \\0 001 377\n0000003\n' od -c
printf 'abc\n' | ok 0 '0000000 141 142 143 012\n0000004\n' od -b
printf 'abc\n' | ok 0 ' 61 62\n' od -A n -t x1 -N 2
printf 'abc\n' | ok 0 '0000002 63 0a\n0000004\n' od -j 2 -t x1
printf '\377\377' | ok 0 '0000000     -1\n0000002\n' od -t d2
printf '\377\377' | ok 0 '0000000  65535\n0000002\n' od -t u2
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' | ok 0 '0000000 61 61 61 61 61 61 61 61 61 61 61 61 61 61 61 61\n*\n0000060\n' od -t x1
printf 'ab' | ok 0 '0000000  61  62\n          a   b\n0000002\n' od -t x1 -t c
bad 2 '' od -t q
