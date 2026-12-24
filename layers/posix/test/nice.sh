# nice & renice. ps shows the values
v='ps -p $$ -o nice= | tr -d " "'
ok 0 '10\n' nice sh -c "$v"
ok 0 '3\n' nice -n 3 sh -c "$v"
ok 0 '7\n' nice -n 3 nice -n +4 sh -c "$v"
ok 0 '-20\n19\n' sh -c 'nice -n -99999999999 sh -c "$1"; nice -n 99 sh -c "$1"' sh "$v"
ok 3 '' nice sh -c 'exit 3'
bad 127 '' nice nosuchcommand
bad 126 '' nice /etc/passwd
bad 1 '' nice
bad 1 '' nice -n x true
bad 2 '' nice -z true
ok 0 '4\n-5\n' sh -c 'sleep 9 & renice -n 4 $!; ps -p $! -o nice= | tr -d " "; renice -p -n -9 $!; ps -p $! -o nice= | tr -d " "; kill $!'
# process 1 leads a group
ok 0 "" renice -g -n 0 1
bad 1 '2\n' sh -c 'renice -n 2 999999 $$; r=$?; ps -p $$ -o nice= | tr -d " "; exit $r'
ok 0 '' renice -n 0 -u root
ok 0 '' renice -n 0 -u 0
bad 1 '' renice -n 0 -u nobody
bad 1 '' renice -n 1 0
bad 1 '' renice -n 1 x
bad 2 '' renice 1
bad 2 '' renice -n 1
# it keeps its turn while it asks os for things. [ would be a program, that waits for a turn of its own
ok 0 'done\n' sh -c 'while :; do :; done & timeout 9 nice -n 19 sh -c "i=; until case \$i in ??????????????????????????????????????????????????) ;; *) false ;; esac; do : </dev/null; i=x\$i; done; echo done"; r=$?; kill $!; exit $r'
