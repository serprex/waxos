# XSI's options of posix's tools
filt='sed 1q'
ok 0 'Filesystem 512-blocks Used Available Capacity Ifree Mounted on\n' df -t
filt='sed 1d | grep -cE "^[^ ]+( [0-9]+){3} [0-9]+% [0-9]+ /"'
ok 0 '1\n' df -t /
filt=
printf 'abcdefghijklmnopqrstuvwxyz' >od.a
ok 0 '0000010   i   j   k   l   m   n   o   p   q   r   s   t   u   v   w   x\n0000030   y   z\n0000032\n' od -c od.a 10
ok 0 '0000024   u   v   w   x   y   z\n0000032\n' od -c od.a +20.
ok 0 '0000030   y   z\n0000032\n' od -c +30 <od.a
bad 1 '0000032\n' od od.a 1b
# a second file whose name isn't a number is one
bad 1 '0000000 061141\n0000002\n' sh -c 'printf ab >od.b; od od.b x9'
# with -j the last is a file
bad 1 '0000001 000142\n0000002\n' od -j 1 od.b 0
ok 0 'F S UID PID PPID C PRI NI ADDR SZ WCHAN TT TIME CMD\n' sh -c 'ps -l | head -n 1 | sed "s/  */ /g; s/^ //; s/ $//"'
ok 0 'F S UID PID PPID C PRI NI ADDR SZ WCHAN STIME TT TIME CMD\n' sh -c 'ps -fl | head -n 1 | sed "s/  */ /g; s/^ //; s/ $//"'
ok 0 '- S 0 - 0 -\n' sh -c 'sleep 9 & sleep 0.2; ps -l -p $! | sed "1d; s/  */ /g; s/^ //" | cut -d " " -f 1-3,7-9; kill $!'
ok 0 'root\n' sh -c 'ps -f -p $$ | sed "1d; s/ .*//"'
ok 0 'yes\n' sh -c 'ps -n x -w -g 1 -o pid= | grep -q "^ *$$\$" && echo yes'
ok 0 '' ps -g 77777 -o pid=
ok 1 '' sh -c 'ps -d -o pid= | grep "^ *1$"'
# the sticky bit
mkdir st
filt='cut -c1-10'
ok 0 '' chmod 1755 st
ok 0 'drwxr-xr-t\n' ls -ld st
ok 0 '' chmod o-x st
ok 0 'drwxr-xr-T\n' ls -ld st
ok 0 '' chmod -- -t st
ok 0 'drwxr-xr--\n' ls -ld st
ok 0 '' chmod +t st
ok 0 'drwxr-xr-T\n' ls -ld st
ok 0 '' chmod a-t,a+t st
ok 0 'drwxr-xr-T\n' ls -ld st
filt=
ok 0 'st\n' find st -perm -1000
