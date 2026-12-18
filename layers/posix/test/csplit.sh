printf 'a\nx1\nb\nx2\nc\n' >c.txt
ok 0 '2\n5\n5\n' csplit c.txt '/^x/' '{1}'
ok 0 'a\n' cat xx00
ok 0 'x1\nb\n' cat xx01
ok 0 'x2\nc\n' cat xx02
ok 0 '7\n' csplit -f p -n 3 c.txt '%b%'
ok 0 'b\nx2\nc\n' cat p000
ok 0 '' csplit -s c.txt 3 '/c/-1'
ok 0 'a\nx1\n' cat xx00
ok 0 'b\n' cat xx01
ok 0 'x2\nc\n' cat xx02
bad 1 '2\n' csplit -k c.txt 2 '/zz/'
rm -f xx*
bad 1 '2\n' csplit c.txt 2 '/zz/'
ok 1 '' test -e xx00
bad 1 '2\n' csplit -f "a'b" c.txt 2 '/zz/'
ok 1 '' test -e "a'b00"
rm -f xx* p0*
printf '1a\n2b\n3cc\n4\n5\n6\n7\n' >c2.txt
ok 0 '6\n12\n' csplit c2.txt '/\(.\)\1/'
ok 0 '3cc\n4\n5\n6\n7\n' cat xx01
rm -f xx*
# a line number then {1} splits every that many lines
ok 0 '3\n7\n8\n' csplit c2.txt 2 '{1}'
