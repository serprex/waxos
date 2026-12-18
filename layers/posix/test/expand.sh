printf 'a\tb\n' | ok 0 'a       b\n' expand
printf 'a\tb\tc\n' | ok 0 'a   b   c\n' expand -t 4
printf '\ta\tb\tc\n' | ok 0 '  a  b c\n' expand -t 2,5
bad 2 '' expand -t 4,2
