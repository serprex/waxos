printf 'a:b:c\nnone\n' | ok 0 'b\nnone\n' cut -d: -f2
printf 'a:b:c\nnone\n' | ok 0 'a:c\n' cut -s -d : -f 1,3
printf 'a:b:c\n' | ok 0 'b:c\n' cut -d: -f2-
printf 'a\tb\tc\n' | ok 0 'a\tb\n' cut -f-2
printf 'abcdef\n' | ok 0 'bcf\n' cut -c 2-3,6
printf 'abcdef\n' | ok 0 'ace\n' cut -b '1 3 5'
printf 'abcdef\n' | ok 0 'def\n' cut -c 4-
bad 2 '' cut -f 0
bad 2 '' cut -c 3-2
bad 2 '' cut x
