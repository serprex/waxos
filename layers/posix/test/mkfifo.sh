ok 0 '' mkfifo -m 600 mkfifo.p
filt='cut -c1-10'
ok 0 'prw-------\n' ls -l mkfifo.p
filt=
bad 1 '' mkfifo mkfifo.p
bad 2 '' mkfifo -m zz mkfifo.q
# more than a fifo holds, & a reader that leaves
ok 0 '300000\n' sh -c 'mkfifo mf; head -c 300000 /dev/zero >mf & wc -c <mf | tr -d " "; wait'
ok 0 '141\n' sh -c '{ cat /dev/zero >mf 2>/dev/null; echo $? >mfs; } & head -c 1 mf >/dev/null; wait; cat mfs'
ok 0 'a\n' sh -c 'echo a >mf & cat mf; wait'
