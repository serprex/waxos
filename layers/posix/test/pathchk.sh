ok 0 '' pathchk a/b/c
ok 0 '' pathchk -p a/b.c_d-e
bad 1 '' pathchk -p 'a b'
bad 1 '' pathchk -p abcdefghijklmno
ok 0 '' pathchk abcdefghijklmno
bad 1 '' pathchk -P ''
bad 1 '' pathchk -P a/-b
bad 2 '' pathchk
bad 1 '' pathchk -pP a/-b
ok 0 '' pathchk -- -b
bad 2 '' pathchk -x a
