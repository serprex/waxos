printf 'a\na\nb\na\n' | ok 0 'a\nb\na\n' uniq
printf 'a\na\nb\n' | ok 0 '2 a\n1 b\n' uniq -c
printf 'a\na\nb\n' | ok 0 'a\n' uniq -d
printf 'a\na\nb\n' | ok 0 'b\n' uniq -u
printf '1 a\n2 a\n3 b\n' | ok 0 '1 a\n3 b\n' uniq -f 1
printf 'xa\nya\n' | ok 0 'xa\n' uniq -s 1
printf '1\n01\n' | ok 0 '1\n01\n' uniq
printf 'a\na\n' >in; ok 0 '' uniq in o; ok 0 'a\n' cat o
