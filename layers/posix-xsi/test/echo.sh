# takes the place of posix's test in /test, as this echo does in /bin
ok 0 'a b  c\n' echo a b ' c'
ok 0 '\n' echo
ok 0 '-n x\n' echo -n x
ok 0 'a\nb\n' echo 'a\nb'
ok 0 'a\tb\\c\a\b\f\r\v\n' echo 'a\tb\\c\a\b\f\r\v'
ok 0 'one tw' echo one 'tw\co' three
ok 0 'A1 \0018 \001x\n' echo '\01011' '\0018' '\01x'
ok 0 '\\q \\\n' echo '\q' '\'
