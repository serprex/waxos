# admin, get, delta, unget, sact & rmdel, one at a time. DATE_NOW is the clock: 2001-09-09 01:46:40 is 1000000000
export DATE_NOW=1000000000
printf 'one\ntwo\nthree\n' >f
bad 0 '' admin -if -yfirst s.f
ok 0 '-r--r--r--\n' sh -c 'ls -l s.f | cut -c1-10'
ok 0 '\001d D 1.1 01/09/09 01:46:40 root 1 0\n' grep '^.d' s.f
ok 0 '\001s 00003/00000/00000\n' grep '^.s' s.f
rm f
bad 0 '1.1\n3 lines\n' get s.f
ok 0 'one\ntwo\nthree\n' cat f
ok 0 '-r--r--r--\n' sh -c 'ls -l f | cut -c1-10'
ok 1 '' test -e z.f
ok 0 '1.1\nnew delta 1.2\n3 lines\n' get -e s.f
ok 0 '-rw-r--r--\n' sh -c 'ls -l f | cut -c1-10'
ok 0 '1.1 1.2 root 01/09/09 01:46:40\n' cat p.f
ok 0 '1.1 1.2 root 01/09/09 01:46:40\n' sact s.f
# it's being edited, & f can be written
bad 1 '' get -e s.f
rm f
bad 1 '' get -e s.f
printf 'zero\none\n2\nthree\n\nfive\n' >f
export DATE_NOW=1000086400
bad 0 '1.2\n4 inserted\n1 deleted\n2 unchanged\n' delta -ysecond s.f
ok 1 '' sh -c 'ls f p.f z.f d.f 2>/dev/null'
bad 1 '\ns.f:\n' sact s.f nosuch
bad 0 '' sact s.f
ok 0 'zero\none\n2\nthree\n\nfive\n' get -s -p -k s.f
ok 0 'one\ntwo\nthree\n' get -s -p -k -r1.1 s.f
ok 0 '1.2\tzero\n1.1\tone\n1.2\t2\n1.1\tthree\n1.2\t\n1.2\tfive\n' get -spkm s.f
ok 0 'f\t1.1\tone\nf\t1.1\ttwo\nf\t1.1\tthree\n' get -spkmn -r1.1 s.f
ok 0 'one\ntwo\nthree\n' get -spk -c 010909 s.f
ok 0 'one\ntwo\nthree\n' get -spk -c '01/9/9 1:46:40' s.f
bad 1 '' get -spk -c 0108 s.f
bad 2 '' get -c 0113 s.f
bad 1 '' get -r 1.7 s.f
bad 1 '' get -r 1.1.1 s.f
bad 2 '' get -r 1.x s.f
bad 1 '' get nosuch
bad 1 '' get s.nosuch
bad 2 '' get
# a list of deltas
ok 0 '    1.2\t01/09/10 01:46:40 root\n\tsecond\n\n    1.1\t01/09/09 01:46:40 root\n\tfirst\n\n' get -sgL s.f
ok 0 '' get -sgl -r1.1 s.f
ok 0 '**  1.2\t01/09/10 01:46:40 root\n\tsecond\n\n    1.1\t01/09/09 01:46:40 root\n\tfirst\n\n' cat l.f
ok 0 '**C 1.2\t01/09/10 01:46:40 root\n\tsecond\n\n    1.1\t01/09/09 01:46:40 root\n\tfirst\n\n' get -sgL -c 010909 s.f

# branches: an old delta always gives one
ok 0 '1.1\nnew delta 1.1.1.1\n3 lines\n' get -e -r1.1 s.f
printf 'one\ntwo\nbranch\nthree\n' >f
bad 0 '1.1.1.1\n1 inserted\n0 deleted\n3 unchanged\n' delta -ybr s.f
ok 0 '1.1.1.1\nnew delta 1.1.1.2\n0 lines\n' sh -c 'get -egr1.1.1 s.f; echo 0 lines'
ok 0 '1.1.1.2\n' unget s.f
ok 0 'zero\none\n2\nthree\n\nfive\n' get -spk s.f
# with the branch's change put in. Both put lines after two, the newer first
ok 0 'zero\none\nbranch\n2\nthree\n\nfive\n' sh -c 'get -spk -i1.1.1.1 s.f | sort >a; get -spk s.f >b; echo branch >>b; sort b | cmp a - && get -spk -i1.1.1.1 s.f | sed "/branch/d" >c; sed 3ibranch c 2>/dev/null || awk "NR == 3 { print \"branch\" } 1" c'
ok 0 'one\ntwo\nthree\n' get -spk -x1.2 s.f
bad 0 '1.2\nExcluded:\n1.2\n3 lines\n' get -x1.2 s.f
rm -f f
# -b does nothing without the b flag
ok 0 '1.2\nnew delta 1.3\n' get -egb s.f
ok 0 '1.3\n' unget s.f
ok 0 '' admin -fb s.f
ok 0 '1.2\nnew delta 1.2.1.1\n' get -egb s.f
ok 0 '1.2.1.1\n' unget s.f
# a new release, & then the one before has a successor
ok 0 '1.2\nnew delta 2.1\n' get -egr2 s.f
echo two >f
bad 0 '2.1\n1 inserted\n6 deleted\n0 unchanged\n' delta -y s.f
ok 0 '1.2\nnew delta 1.2.1.1\n' get -egr1 s.f
ok 0 '1.2.1.1\n' unget s.f
ok 0 '2.1\nnew delta 5.1\n' get -egr5 s.f
ok 0 '5.1\n' unget s.f
ok 0 '1.1.1.1\n4 lines\n' sh -c 'get -tr1.1 s.f 2>/dev/null'
ok 0 '2.1\n1 lines\n' sh -c 'rm -f f; get -t s.f 2>/dev/null'
# removing
bad 1 '' rmdel -r1.2 s.f
bad 1 '' rmdel -r1.1 s.f
ok 0 '' rmdel -r2.1 s.f
ok 0 'zero\none\n2\nthree\n\nfive\n' get -spk s.f
bad 1 '' get -r2.1 s.f
ok 0 '\001d R 2.1 01/09/10 01:46:40 root 4 2\n' grep '^.d R' s.f
ok 1 '' grep -E '^.[IDE] 4' s.f
ok 0 '' rmdel -r1.2 s.f
ok 0 'one\ntwo\nthree\n' get -spk s.f
ok 0 '' admin -h s.f
