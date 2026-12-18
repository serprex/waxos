printf 'a b\nc\n' | ok 0 'a b c\n' xargs
printf 'a b\nc\n' | ok 0 'x a b c\n' xargs echo x
printf 'a b c d e\n' | ok 0 'a b\nc d\ne\n' xargs -n 2
printf 'a b\nc\nd e\n' | ok 0 'a b\nc\nd e\n' xargs -L 1
printf 'a \nb\nc\n' | ok 0 'a b\nc\n' xargs -L 1
printf "'a b' \"c d\" e\\\\ f\n" | ok 0 'a b|c d|e f|' xargs printf '%s|'
printf 'a\nSTOP\nb\n' | ok 0 'a\n' xargs -E STOP
printf '  one\ntwo 2\n' | ok 0 '[one]\n[two 2]\n' xargs -I X echo '[X]'
printf 'a\0b c\0' | ok 0 'a|b c|' xargs -0 printf '%s|'
printf '' | ok 0 '\n' xargs
printf '' | ok 0 '' xargs -r
printf 'a b\n' | bad 0 'a b\n' xargs -t
printf 'a\n' | ok 123 '' xargs false
printf 'a\n' | bad 127 '' xargs nosuchcmd
printf "'a\n" | bad 1 '' xargs
