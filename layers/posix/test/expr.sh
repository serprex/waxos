ok 0 '3\n' expr 1 + 2
ok 0 '7\n' expr 1 + 2 '*' 3
ok 0 '9\n' expr '(' 1 + 2 ')' '*' 3
ok 0 '-2\n' expr 5 / -2
ok 0 '1\n' expr 5 % 2
ok 1 '0\n' expr 2 '<' 1
ok 0 '1\n' expr 10 '>' 9
ok 0 '1\n' expr abc '<' abd
ok 0 'a\n' expr a '|' b
ok 0 'b\n' expr '' '|' b
ok 1 '0\n' expr 0 '&' b
ok 1 '\n' expr ''
bad 2 '' expr a + 1
bad 2 '' expr 1 /
bad 2 '' expr 1 / 0
ok 0 '3\n' expr abcd : 'a.c'
ok 1 '0\n' expr abcd : 'b'
ok 0 'bc\n' expr abcd : 'a\(.*\)d'
ok 1 '\n' expr abcd : 'x\(.*\)'
ok 0 '6\n' expr 2 '*' abc : '.*'
ok 0 '2\n' expr a.bc : '.*\.'
ok 0 'ab\n' expr abab : '\(.*\)\1'
ok 1 '\n' expr abac : '\(..*\)\1'
ok 0 '4\n' expr abab : 'a[b]*ab'
ok 0 '9223372036854775807\n' expr 9223372036854775806 + 1
ok 0 '5\n' expr -- 5
ok 0 '7\n' expr 007
ok 0 'ab\n' expr '(' ab ')'
bad 2 '' expr '(' 1
bad 2 '' expr 1 2
bad 2 '' expr a : '\('
ok 0 '1\n' expr -3 '<' 2
ok 1 '0\n' expr 0 '|' ''
ok 0 '1\n' expr a = a '&' 1
ok 0 '3\n' expr 'aé€' : '.*'
ok 0 'é\n' expr 'aé€' : '.\(.\)'
