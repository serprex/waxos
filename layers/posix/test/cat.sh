printf 'a\nb\n' | ok 0 'a\nb\n' cat
printf 'x' >f1; printf 'y\n' >f2
printf 'in\n' | ok 0 'xin\ny\n' cat f1 - f2
ok 0 'x' cat -u f1
bad 1 'x' cat f1 nosuch
mkdir d1; : >d1/f
bad 1 'x' cat d1 f1
bad 2 '' cat -z
