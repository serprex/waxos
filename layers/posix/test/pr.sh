export DATE_NOW=1797550800
printf 'a\nb\n' | ok 0 'a\nb\n' pr -t
printf 'a\nb\n' | ok 0 '\n\nDec 17 23:40 2026    Page 1\n\n\na\nb\n\n\n\n\n\n\n' pr -l 13
printf 'a\nb\n' | ok 0 '\n\nDec 17 23:40 2026  T  Page 1\n\n\na\n\nb\n\n\n\n\n\n\n' pr -d -l 14 -h T
printf '1\n2\n3\n4\n5\n' | ok 0 '1    4\n2    5\n3\n' pr -t -2 -w 10
printf '1\n2\n3\n4\n5\n' | ok 0 '1    2\n3    4\n5\n' pr -t -a -2 -w 10
printf '1\n2\n3\n' | ok 0 '1,3\n2\n' pr -t -2 -s,
printf 'a\nb\n' | ok 0 '    1\ta\n    2\tb\n' pr -t -n
printf 'a\nb\n' | ok 0 '  a\n  b\n' pr -t -o 2
printf 'a\nb\nc\n' | ok 0 'c\n' pr -t -l 2 +2
printf 'x\ny\n' >f; printf '1\n' >g; ok 0 'x    1\ny\n' pr -t -m -w 10 f g
unset DATE_NOW
# the header's date is the file's, & now for stdin & -m
x touch -t 200102030405 f
filt='sed -n 3p'
ok 0 'Feb  3 04:05 2001  f  Page 1\n' pr f
ok 0 'Feb  3 04:05 2001  T  Page 1\n' pr -h T f
export DATE_NOW=1797550800
ok 0 'Dec 17 23:40 2026    Page 1\n' pr -m f g
ok 0 'Dec 17 23:40 2026    Page 1\n' pr - <f
unset DATE_NOW
filt=
printf 'a\nb\nc\nd\n' | ok 0 '' pr -l 13 +3
printf 'a\nb\nc\nd\n' | ok 0 'a  c\nb  d\n' pr -t -2 -w 6 -l 20
printf 'a\n' | ok 0 'a\n\f' pr -t -F
printf 'x\n' | ok 0 ' 1:x\n' pr -t -n:2
bad 1 '' pr nosuch
ok 1 '' pr -r nosuch
bad 2 '' pr -Z
