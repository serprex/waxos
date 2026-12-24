# logger. Others may add to the log too, so these look for their own tag
log=${WAXBIN:+$WAXBIN/..}/var/log/messages
t=t$$.$PPID.$(date +%s)
logged() { sed -n "s/^20[0-9][0-9]-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-6][0-9]Z \([^ ]* \)$t/\1/p" "$log"; }
ok 0 '' logger -t $t.a one 'two  three'
printf 'l1\n\nl2\n' | ok 0 '' logger -t $t.b -p local3.err
echo f1 >in
ok 0 '' logger -t $t.c -f in
ok 0 '' logger -i -t $t.d x
logged | sed 's/\[[0-9][0-9]*\]/[N]/' >got
ok 0 'user.notice .a: one two  three\nlocal3.err .b: l1\nlocal3.err .b: l2\nuser.notice .c: f1\nuser.notice .d[N]: x\n' cat got
bad 2 '' logger -p user.loud x
bad 2 '' logger -p x
bad 1 '' logger -f nosuch
