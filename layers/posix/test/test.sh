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
