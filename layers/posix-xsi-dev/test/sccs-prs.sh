export DATE_NOW=1000000000
printf '%%I%%\na\nb\n' >p
ok 0 '' admin -ip -yfirst -ftc s.p
filt='sed "s|^/.*/s.p:|PATH:|"'
ok 0 'PATH:\n\nD 1.1 01/09/09 01:46:40 root 1 0\t00003/00000/00000\nMRs:\nCOMMENTS:\nfirst\n\n' prs s.p
filt=
export DATE_NOW=1000086461
ok 0 '1.1\nnew delta 1.2\n3 lines\n' sh -c 'rm p; get -e s.p'
printf '%%I%%\na\nc\nd\n' >p
ok 0 '1.2\n2 inserted\n1 deleted\n2 unchanged\n3c3,4\n< b\n---\n> c\n> d\n' delta -p '-ytwo
lines' s.p
ok 0 '1.2 1 2 01 09 10 01:47:41 01 47 41 root 2 1 D\n' prs '-d:I: :R: :L: :Dy: :Dm: :Dd: :T: :Th: :Tm: :Ts: :P: :DS: :DP: :DT:' s.p
ok 0 '00002/00001/00002 // two\nlines\n\n' prs '-d:DL: :DI: :C:' s.p
ok 0 'c no none no no no none none p none none none no s.p @(#)\n' prs '-d:Y: :MF: :MP: :KF: :BF: :J: :LK: :Q: :M: :FB: :CB: :Ds: :ND: :F: :Z:' s.p
ok 0 '@(#)p\t1.1\t@(#)c p 1.1@(#)\n' prs -r1.1 '-d:W:\t:A:' s.p
ok 0 'none\n t c\n %%I%%\na\nb\n:XX:\\q\n' prs -r1.1 '-d:UN: :FL: :GB::XX:\q' s.p
ok 0 '\001I 2\n' sh -c 'prs -d:BD: s.p | grep I.2'
ok 0 '1.2\n1.1\n' prs -e -r1.2 -d:I: s.p
ok 0 '1.2\n1.1\n' prs -l -r1.1 -d:I: s.p
ok 0 '1.1\n' prs -e -c010909 -d:I: s.p
ok 0 '1.2\n' prs -l -c010909 -d:I: s.p
ok 0 '' rmdel -r1.2 s.p
ok 0 '1.1\n' prs -d:I: s.p
ok 0 'R1.2\nD1.1\n' prs -a -e -r1.2 -d:DT::I: s.p
bad 1 '' prs -r1.2 s.p
# a dir, & names from stdin
mkdir only
cp s.p only
ok 0 '1.1\n' prs -d:I: only
printf 's.p\nx\ns.gone\n' | ok 0 '\ns.p:\n1.1\n3 lines\n' sh -c 'rm -f p; get -'
# val
ok 0 '' val -r1.1 -yc -mp s.p
ok 3 's.p: its type isn'"'"'t x\ns.p: its name isn'"'"'t q\n' val -yx -mq s.p
ok 4 '' val -s -r1.2 s.p
ok 8 '' val -s -r1 s.p
ok 8 '' val -s -r1.0 s.p
ok 16 '' val -s s.gone
ok 128 '' val -s
ok 64 '' sh -c 'val -s -z s.p'
ok 64 '' sh -c 'val -s -mp -mp s.p >&2 2>/dev/null'
printf -- '-r1.1 s.p\n-r9.1 s.p\n-s -yx s.p\n' | ok 6 '-r9.1 s.p\n\n s.p: there'"'"'s no delta 9.1\n' val -
