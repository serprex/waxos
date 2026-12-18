printf 'one\ntwo\nthree\n' >e.txt
printf ',p\n2\ns/w/W/p\n$a\nfour\n.\n1,$n\ng/o/s/o/0/g\n,p\nu\n,l\n/thr/d\n=\n1m$\n,p\nt0\n1,2j\n,p\nw e2.txt\nq\n' >cmds
ok 0 '14\none\ntwo\nthree\ntwo\ntWo\n1\tone\n2\ttWo\n3\tthree\n4\tfour\n0ne\ntW0\nthree\nf0ur\none$\ntWo$\nthree$\nfour$\n3\ntWo\nfour\none\nonetWo\nfour\none\n16\n' ed e.txt <cmds
ok 0 'onetWo\nfour\none\n' cat e2.txt
printf 'a\nx\ny\n.\nw\nq\n' | ok 0 '' ed -s e3.txt
ok 0 'x\ny\n' cat e3.txt
printf '1d\nq\nq\n' | ok 1 '?\n' ed -s e3.txt
printf '/y/i\nnew\n.\n,s/^/>/\nw\nr !printf "z\\\\n"\n$p\nQ\n' | ok 0 'z\n' ed -s e3.txt
printf 'v/x/d\n,p\nQ\n' | ok 0 '>x\n' ed -s e3.txt
ok 0 '>x\n>new\n>y\n' cat e3.txt
# stdin isn't a terminal, so an error ends it
printf 'zz\nh\n' | ok 1 '?\n' ed -s e2.txt
