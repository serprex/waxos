ok 0 'hello\n' printf 'hello\n'
ok 0 'a=1 b=2 ' printf '%s=%d ' a 1 b 2
ok 0 '  42|42   |002a|52\n' printf '%4d|%-5d|%04x|%o\n' 42 42 42 42
ok 0 '16 8 65\n' printf '%d %d %d\n' 0x10 010 "'A"
ok 0 '3.14\n' printf '%.2f\n' 3.14159
ok 0 'a\tb\n' printf '%b\n' 'a\tb'
ok 0 'x' printf '%bnot\n' 'x\cy'
ok 0 'A\n' printf '\101\n'
ok 0 'A\n' printf '%b\n' '\0101'
ok 0 '[  ab]\n' printf '[%4.2s]\n' abcd
ok 0 'x|\n' printf '%s|%s\n' x
ok 0 '%%\n' printf '%%\n'
ok 0 'a\nb\n' printf '%s\n' a b
bad 1 '1\n' printf '%d\n' 1x
