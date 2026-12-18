printf 'a\nb\nd\n' >x; printf 'b\nc\nd\n' >y
ok 0 'a\n\t\tb\n\tc\n\t\td\n' comm x y
ok 0 'b\nd\n' comm -12 x y
ok 0 'a\n\tc\n' comm -3 x y
ok 0 'a\n' comm -23 x y
bad 2 '' comm x
