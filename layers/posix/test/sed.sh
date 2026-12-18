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
