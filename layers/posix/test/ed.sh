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
# back-references & new lines
printf 'abab\nabc\nxx\n' >e4.txt
printf 'g/\\(.\\)\\1/p\ng/\\(..\\)\\1/s//<\\1>/p\nQ\n' | ok 0 'xx\n<ab>\n' ed -s e4.txt
printf '2s/b/\\\n/p\n1,$n\nu\n1,$p\nQ\n' | ok 0 'c\n1\tabab\n2\ta\n3\tc\n4\txx\nabab\nabc\nxx\n' ed -s e4.txt
printf '1s/b/\\\n/g\n=\n.=\n,p\nQ\n' | ok 0 '5\n3\na\na\n\nabc\nxx\n' ed -s e4.txt
# g's list: several commands, text, & an s that makes lines
printf 'g/a/s/a/A/\\\ns/b/B/\n,p\nQ\n' | ok 0 'ABab\nABc\nxx\n' ed -s e4.txt
printf 'g/^a/a\\\nnew\\\n.\\\n-p\n,p\nu\n,p\nQ\n' | ok 0 'abab\nabc\nabab\nnew\nabc\nnew\nxx\nabab\nabc\nxx\n' ed -s e4.txt
printf 'g/c/s/b/\\\\\\\n/\n,p\nQ\n' | ok 0 'abab\na\nc\nxx\n' ed -s e4.txt
printf 'v/a/d\n,p\nG/a/\ns/a/1/\n&\n,p\nQ\n' | ok 0 'abab\nabc\nabab\nabc\n1bab\n1bc\n' ed -s e4.txt
# marks go with a line that moves
printf "1ka\n1m\$\n'a=\n'ap\n1t0\n'a=\n,p\nQ\n" | ok 0 '3\nabab\n4\nabc\nabc\nxx\nabab\n' ed -s e4.txt
printf '3m0\n,p\n1,2m3\n,p\nQ\n' | ok 0 'xx\nabab\nabc\nabc\nxx\nabab\n' ed -s e4.txt
# the rest of the commands
printf '2i\nI\n.\n.p\n$c\nC\n.\n,p\n0a\nT\n.\n1p\nQ\n' | ok 0 'I\nabab\nI\nabc\nC\nT\n' ed -s e4.txt
printf '/abc/;+1p\n?ab?=\n//\n;p\nQ\n' | ok 0 'abc\nxx\n2\nabab\nabab\nabc\nxx\n' ed -s e4.txt
printf 's/x/y/\ns/x/%%/p\ns/z/q\nQ\n' | ok 1 'yy\n?\n' ed -s e4.txt
printf '1,2w !cat -\n1r !echo r\n,p\nw e5.txt\nf\nq\n' | ok 0 'abab\nabc\nabab\nr\nabc\nxx\ne4.txt\n' ed -s e4.txt
ok 0 'abab\nr\nabc\nxx\n' cat e5.txt
printf 'f e6.txt\n!echo %% \\%%\n!!\nQ\n' | ok 0 'e6.txt\necho e6.txt %%\ne6.txt %%\necho e6.txt %%\ne6.txt %%\n' ed -s e4.txt
printf 'H\n9p\n' | ok 1 '?\nbad address\n' ed -s e4.txt
printf '1W e5.txt\nw !wc -l\ne e5.txt\n$=\nq\n' | ok 0 '5\n3\n12\n19\n5\n' sh -c "ed e4.txt | sed '1d;s/ *\$//'"
printf 'a\nno end' | ok 1 '?\n' ed -s
printf 'a\nx\n.\nwq e7.txt\np\n' | ok 0 '2\n' ed
ok 0 'x\n' cat e7.txt
printf ',d\n,p\n' | ok 1 '?\n' ed -s e4.txt
printf 'n\nl\nq\n' | ok 0 '3\txx\nxx$\n' ed -s e4.txt
# what's kept from one command to the next, & what g frees for each line
printf '!echo a\n/x/\ns/x/y/p\n//\n!!\n/a/\ns//%%/p\nf\nQ\n' | ok 0 'a\nxx\nyx\nyx\necho a\na\nabab\nybab\ne4.txt\n' ed -s e4.txt
printf 'g/a/s/a/b/\\\ns/b/&&/\\\nt0\n,p\nu\n,p\nQ\n' | ok 0 'bbbc\nbbbab\nbbbab\nbbbc\nxx\nabab\nabc\nxx\n' ed -s e4.txt
