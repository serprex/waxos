printf 'one\ntwo\nthree\nfour\n' >s.txt
ok 0 '0ne\ntw0\nthree\nf0ur\n' sed 's/o/0/g' s.txt
ok 0 'two\nthree\n' sed -n '2,3p' s.txt
ok 0 'one\nfour\n' sed '/two/,/three/d' s.txt
ok 0 'one\nwto\nthree\nfour\n' sed 's/\(t\)\(w\)/\2\1/' s.txt
ok 0 'top\none\ntwo\nthree\nfour\nend\n' sed -e '1i\' -e 'top' -e '$a\' -e 'end' s.txt
ok 0 '4\n' sed -n '$=' s.txt
ok 0 'One\nTWO\n' sed 'y/otw/OTW/;2q' s.txt
ok 0 'two\none\nfour\nthree\n' sed -n 'h;n;G;p' s.txt
ok 0 'one two\nthree four\n' sed '$!N;s/\n/ /' s.txt
ok 0 '[o]n[e]\ntw[o]\nthr[ee]\nf[o]ur\n' sed -E 's/(o+)|(e+)/[\1\2]/g' s.txt
printf 'a\tb\001\n' | ok 0 'a\\tb\\001$\n' sed -n l
echo abc | ok 0 '-a-b-c-\n' sed 's/x*/-/g'
echo abc | ok 0 'XaXcX\n' sed 's/b*/X/g'
echo ab | ok 0 '    ab\n' sed ':a;s/^.\{1,5\}$/ &/;ta'
ok 0 'one\nchanged\nthree\nfour\n' sed '2c\
changed' s.txt
ok 0 'one\nnew\nfour\n' sed '2,3c\
new' s.txt
ok 0 'two\n' sed -n '/one/{n;p;}' s.txt
echo foooo | ok 0 'fo0oo\n' sed 's/o/0/2'
ok 0 'two\nthree\n' sed '1d;$d' s.txt
ok 0 '2\ntwo\n3\nthree\n' sed '2,3!d;=' s.txt
ok 0 'one\ntwo\nthree\n4\nfour\n' sed '1!{/u/=;}' s.txt
ok 0 'one\ntwo\n' sed '/w/q' s.txt
ok 3 'one\n' sed 'q3' s.txt
ok 0 'one\none\n' sed -n '/one/p;//p' s.txt
printf 'a\nb\n' >rin
ok 0 'one\na\nb\ntwo\n' sed '1r rin
2q' s.txt
sed 's/e/&&/w wout' s.txt >/dev/null
ok 0 'onee\nthreee\n' cat wout
printf 'x\n\ny\n' | ok 0 'x\ny\n' sed '/^$/d'
printf 'a\nb\nc\n' | ok 0 'c\nb\na\n' sed -n '1!G;h;$p'
printf 'a b\n' | ok 0 'a/b\n' sed 's|[ ]|/|'
printf 'a.b\n' | ok 0 'a\\b\n' sed 's/\./\\/'
printf '#n\np\n' >script
ok 0 'one\n' sed -f script -e 1q s.txt
bad 1 '' sed 'k' s.txt
bad 1 '' sed 'b nolabel' s.txt
bad 1 '' sed '{p' s.txt
# back-references, i, & what the delimiter can be
printf 'abab cdcd\nxy\n' | ok 0 '<ab> <cd>\nxy\n' sed 's/\(..\)\1/<\1>/g'
printf 'aabb\n' | ok 0 '[a][b]\n' sed -E 's/(.)\1/[\1]/g'
printf 'abba\nabab\n' | ok 0 'abba\n' sed -n '/\(.\)\(.\)\2\1/p'
printf 'Foo fOO\n' | ok 0 'x x\n' sed 's/foo/x/gi'
printf 'a|b\n' | ok 0 'a-b\n' sed 's|a\|b|a-b|'
printf 'a,b\n' | ok 0 'a;b\n' sed 's,\,,;,'
printf 'a/b\n' | ok 0 'a-b\n' sed 's/[/]/-/'
printf 'a&b\n' | ok 0 'a&&b\n' sed 's/&/\&&/'
printf 'ab\n' | ok 0 'a\nb\n' sed 's/b/\
b/'
printf 'a\nb\n' | ok 0 'b a\n' sed -n '1h;2{G;s/\n/ /;p;}'
printf '1\n2\n3\n' | ok 0 '1\n2\n3\n' sed '$!N;1!P;D'
printf 'x1\nx2\nx3\n' | ok 0 'x2\nx3\n!\n' sed '$!{h;d;};x;G;a\
!'
printf 'a b\n' | ok 0 'a\\\nb\n' sed 'y/ /\n/;s/\n/\\&/'
printf 'a/b\\\n' | ok 0 'a\\b/\n' sed 'y/\/\\/\\\//'
printf 'a\nb\n' | ok 0 'a\n!\nb\n!\n' sed 'a !'
printf '1\n2\n3\n4\n' | ok 0 '1\n4\n' sed '2,/3/d'
printf '1\n2\n3\n4\n' | ok 0 '1\n3\n4\n' sed '2,1d'
printf '1\n2\n3\n4\n' | ok 0 '1\n2\n3\n4\n' sed ':a;N;$!ba'
printf 'ab\n' | ok 0 'ab$\n' sed -n 'l'
printf 'x\n' | ok 0 'x\nx\n' sed 'w /dev/stdout'
printf 'no newline' | ok 0 'no newline\n' sed ''
: >none
ok 0 '' sed p none
ok 0 'one\n' sed 1q s.txt nosuch
bad 1 'one\ntwo\nthree\nfour\n' sed '' nosuch s.txt
ok 0 'one\ntwo\nthree\nfour\none\n' sed 5q s.txt s.txt
ok 0 '8\n' sed -n '$=' s.txt s.txt
ok 0 'X\n' sed -n '/nomatch/!{s/.*/X/;p;q;}' s.txt
bad 1 '' sed 's/a/b' s.txt
bad 1 '' sed 's/a/b/0' s.txt
bad 1 '' sed 'y/ab/c/' s.txt
bad 1 '' sed 's/\(a/b/' s.txt
bad 1 '' sed '//p' s.txt
bad 1 '' sed 'pp' s.txt
bad 1 '' sed '1p}' s.txt
# characters, not bytes
printf 'aé€b\n' | ok 0 '[a][é][€][b]\n' sed 's/./[&]/g'
printf 'aé€b\n' | ok 0 '-a-é-€-b-\n' sed 's/x*/-/g'
printf 'ÉTÉ\n' | ok 0 'xTx\n' sed 's/é/x/Ig'
# a byte that's no character is one by itself
printf 's/./[&]/g\n' >dot.sed
printf 'a\351b\n' | ok 0 '[a][\351][b]\n' sed -f dot.sed
printf 'a\251\303\251\n' | ok 0 'ax\303\251\n' sed "$(printf 's/\251/x/g')"
