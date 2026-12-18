printf 'abcdefgh\n' | ok 0 'abc\ndef\ngh\n' fold -w 3
printf 'ab cd ef\n' | ok 0 'ab \ncd \nef\n' fold -s -w 4
printf 'a\tb\n' | ok 0 'a\t\nb\n' fold -w 8
printf 'a\tb\n' | ok 0 'a\tb\n' fold -b -w 8
bad 2 '' fold -w 0
