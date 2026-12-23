# stdout isn't a terminal here, so it's as if it had 80 columns. Shows how far each stop is from the one before
filt="tr '\033\r' 'E.' | sed 's/^\.E\[3g//; s/\.E\[K\$//' | awk '{ n = split(\$0, a, \"EH\"); for (i = 1; i < n; i++) printf \"%d \", length(a[i]); print a[n] }'"
ok 0 '8 8 8 8 8 8 8 8 8 \n' tabs
ok 0 '8 8 8 8 8 8 8 8 8 \n' tabs -8 -T xterm
ok 0 '9 9 9 9 9 9 9 9 \n' tabs -Txterm -9
ok 0 '1 9 10 10 \n' tabs 1,10,20,30
ok 0 '1 9 10 10 \n' tabs '1 10 +10 +10'
ok 0 '8 1 \n' tabs 08,09
ok 0 '10 \n' tabs 10,100
ok 0 '1 9 6 20 36 \n' tabs -a
ok 0 '1 9 6 24 32 \n' tabs -a2
ok 0 '1 5 4 4 35 \n' tabs -c2
ok 0 '1 9 45 \n' tabs -s
filt=
bad 2 '' tabs 10,5
bad 2 '' tabs +5
bad 2 '' tabs 0
bad 2 '' tabs 5,x
bad 2 '' tabs ''
bad 2 '' tabs -8 1,2
bad 2 '' tabs -x
ok 0 '\r\033[3g  \033H\r\033[K' tabs 2
ok 0 '\r\033[3g\r\033[K' tabs -0
