mkdir d; printf x >f; : >empty
ok 1 '' test
ok 0 '' test a
ok 1 '' test ''
ok 0 '' test -n a
ok 1 '' test -z a
ok 0 '' test ! ''
ok 0 '' test a = a
ok 1 '' test a != a
ok 0 '' test a '<' b
ok 0 '' test 10 -gt 9
ok 0 '' test ' 10 ' -eq 10
ok 0 '' test -5 -lt 3
ok 0 '' test -d d
ok 1 '' test -f d
ok 0 '' test -f f
ok 0 '' test -s f
ok 1 '' test -s empty
ok 0 '' test -e empty
ok 1 '' test -e nosuch
ok 0 '' test ! -e nosuch
ok 0 '' test '(' a ')'
ok 0 '' test ! a = b
ok 0 '' test f -ef f
ok 0 '' test f -nt nosuch
ok 0 '' test -d
ok 0 '' [ a = a ]
ok 1 '' [ ]
bad 2 '' [ a
bad 2 '' test a -eq 1
bad 2 '' test a b c d e
printf x >m; chmod 644 m
ok 1 '' test -x m
chmod 654 m
ok 0 '' test -x m
ok 0 '' test -x d
ok 0 '' test -r m
ok 0 '' test -w m
ok 1 '' test -w nosuch
ok 1 '' test -u m
ok 1 '' test -g m
ok 1 '' test -k m
chmod 4644 m; ok 0 '' test -u m
chmod 2654 m; ok 0 '' test -g m
chmod 1755 d; ok 0 '' test -k d
mkfifo tpipe
ok 0 '' test -p tpipe
ok 1 '' test -p f
ok 1 '' test -f tpipe
ok 0 '' test -c /dev/null
ok 0 '' test -c /dev/console
ok 1 '' test -b /dev/null
ln -s nosuch l
ok 0 '' test -h l
ok 0 '' test -L l
ok 1 '' test -e l
ok 1 '' test -h f
