printf 'a\n\nb\n' | ok 0 '     1\ta\n       \n     2\tb\n' nl
printf 'a\n\nb\n' | ok 0 '1 a\n2 \n3 b\n' nl -b a -w 1 -s ' '
printf 'a\nb\n' | ok 0 '000010:a\n000015:b\n' nl -n rz -v 10 -i 5 -s :
printf 'a\nb\n' | ok 0 '1     \ta\n2     \tb\n' nl -n ln
printf 'x\nay\n' | ok 0 '       x\n     1\tay\n' nl -b pa
printf 'a\n\\:\\:\\:\nh\n\\:\\:\nb\n' | ok 0 '     1\ta\n\n       h\n\n     1\tb\n' nl
bad 2 '' nl -b q
