# XSI's lists. See tabs.sh of posix's tests for what this shows
filt="tr '\033\r' 'E.' | sed 's/^\.E\[3g//; s/\.E\[K\$//' | awk '{ n = split(\$0, a, \"EH\"); for (i = 1; i < n; i++) printf \"%d \", length(a[i]); print a[n] }'"
ok 0 '1 9 6 20 36 \n' tabs -a
ok 0 '1 9 6 24 32 \n' tabs -a2
ok 0 '1 5 4 4 35 \n' tabs -c2
ok 0 '1 9 45 \n' tabs -s
filt=
bad 2 '' tabs -a 1,2
bad 2 '' tabs -a -8
ok 0 'tabs [-n | -a | -a2 | -c | -c2 | -c3 | -f | -p | -s | -u] [-T type]: sets the terminal'"'"'s tab stops\n' sh -c 'man tabs | sed 1q'
