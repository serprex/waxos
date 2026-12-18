printf 'b\na\nc\n' | ok 0 'a\nb\nc\n' sort
printf 'b\na\nc\n' | ok 0 'c\nb\na\n' sort -r
printf '10\n9\n-1\n1.5\n' | ok 0 '-1\n1.5\n9\n10\n' sort -n
printf '10\n9\n' | ok 0 '10\n9\n' sort
printf 'b 2\na 3\nc 1\n' | ok 0 'c 1\nb 2\na 3\n' sort -k 2
printf 'x:3\ny:10\nz:2\n' | ok 0 'z:2\nx:3\ny:10\n' sort -t : -k 2n
printf 'B\na\nC\n' | ok 0 'a\nB\nC\n' sort -f
printf 'a\nb\na\n' | ok 0 'a\nb\n' sort -u
printf 'a 1\na 2\nb 1\n' | ok 0 'a 1\nb 1\n' sort -u -k 1,1
printf 'a 2\na 1\n' | ok 0 'a 1\na 2\n' sort -k 1,1
printf 'xab\nyaa\n' | ok 0 'yaa\nxab\n' sort -k 1.2
printf '  b\n a\n' | ok 0 ' a\n  b\n' sort -b
printf 'a\nb\n' | ok 0 '' sort -c
printf 'b\na\n' | bad 1 '' sort -c
printf 'b\na\n' | ok 1 '' sort -C
printf 'b\na\n' >in; ok 0 '' sort -o in in; ok 0 'a\nb\n' cat in
printf '1 b 2\n1 a 9\n' | ok 0 '1 a 9\n1 b 2\n' sort -k 1,1n -k 2
bad 2 '' sort -k 0
