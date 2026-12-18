cat >m4in <<'END'
define(`hi', `Hello, $1!')dnl
hi(world) hi(`a,b')
define(`cnt', 0)define(`inc', `define(`cnt', incr(cnt))')inc inc cnt
ifelse(a, b, yes, a, a, second, no)
eval(2**10 + 7 % 3 - (1 << 4)) eval(255, 16) eval(5, 2, 8) eval(-7 / 2) eval(6 & 3 | 8)
len(`hello') index(`hello', `ll') substr(`hello', 1, 3) translit(`hello', `a-z', `A-Z')
pushdef(`x', 1)pushdef(`x', 2)x popdef(`x')x
define(`args', `$# $* $@')args(a, `b', c)
shift(1, 2, 3)
changequote([, ])define([q], [quoted])q [q]
changequote
divert(1)later
divert(0)now
define(`d', defn(`define'))d(`z', 9)z
# comment hi(x)
`quoted # not comment'
ifdef(`hi', defined, undef) ifdef(`nope', defined, undef)
END
ok 0 'Hello, world! Hello, a,b!\n  2\nsecond\n1009 ff 00000101 -3 10\n5 2 ell HELLO\n2 1\n3 a,b,c a,b,c\n2,3\nquoted q\n\nnow\n9\n# comment hi(x)\nquoted # not comment\ndefined undef\nlater\n' m4 m4in
echo 'X Y' | ok 0 '1 Y\n' m4 -DX=1 -DY=2 -UY
echo 'm4exit(3)' | ok 3 '' m4
echo 'eval(1/0)' | bad 1 '\n' m4
