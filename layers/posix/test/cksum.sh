# values from the spec's algorithm, also what every cksum gives
printf '' | ok 0 '4294967295 0\n' cksum
printf 'abc\n' >f
ok 0 '1112837078 4 f\n' cksum f
printf 'abc\n' | ok 0 '1112837078 4\n' cksum
