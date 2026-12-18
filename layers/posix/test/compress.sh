# compress, uncompress & zcat. The bytes are what compress(1) writes, which gzip -d reads
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' | ok 0 '\037\235\220\141\002\012\034\110\260\240\301\200' compress
printf '\037\235\220\141\002\012\034\110\260\240\301\200' | ok 0 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' zcat
printf '\037\235\220\141\002\012\034\110\260\240\301\200' | ok 0 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' uncompress
printf 'hello hello hello hello hello hello\n' >z.a
ok 0 '' compress z.a
ok 1 '' test -e z.a
ok 0 'hello hello hello hello hello hello\n' zcat z.a.Z
ok 0 '' uncompress z.a.Z
ok 1 '' test -e z.a.Z
ok 0 'hello hello hello hello hello hello\n' cat z.a
printf 'hi\n' >z.t
ok 2 '' compress z.t
ok 0 '' test -f z.t
ok 0 '' compress -f z.t
ok 0 '' uncompress z.t
ok 0 'hi\n' cat z.t
bad 1 '' compress z.t.Z
printf 'nope' | bad 1 '' zcat
bad 1 '' zcat nosuch.Z
bad 2 '' compress -b 20 z.t
