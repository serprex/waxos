ok 124 '' timeout 0.1 sleep 9
ok 0 'hi\n' timeout 9 echo hi
ok 7 '' timeout 9 sh -c 'exit 7'
ok 143 '' timeout -p 0.1 sleep 9
ok 137 '' timeout -s KILL -p 0.1 sleep 9
ok 124 '' timeout -s HUP 0.1s sleep 9
ok 0 '' timeout 0 sleep 0.1
ok 0 '' timeout 1m true
ok 0 '' timeout 0.01h true
# one that goes on after TERM gets KILL
ok 137 '' timeout -k 0.2 0.1 sh -c 'trap "" TERM; while :; do :; done'
# one that ends by itself after TERM
ok 124 'bye\n' timeout -k 5 0.2 sh -c 'trap "echo bye; exit 3" TERM; while :; do :; done'
ok 3 'bye\n' timeout -p 0.2 sh -c 'trap "echo bye; exit 3" TERM; while :; do :; done'
# a stopped one
ok 124 '' timeout 0.2 sh -c 'kill -STOP $$'
# what it started goes too, but not with -f
ok 0 '0\n' sh -c 'timeout 0.2 sh -c "sleep 7.65 & sleep 7.65"; sleep 0.1; ps -o args= | grep -c "^/bin/sleep 7.65" | tr -d " "'
ok 0 '1\n' sh -c 'timeout -f 0.2 sh -c "sleep 7.64 & wait; :"; ps -o args= | grep -c "^/bin/sleep 7.64" | tr -d " "; kill $(ps -o pid= -o args= | awk "/sleep 7.64/ && !/awk/ { print \$1 }")'
# signals are passed on
ok 0 '143\n' sh -c 'timeout 9 sleep 9 & sleep 0.2; kill $!; wait $!; echo $?'
bad 127 '' timeout 1 nosuchcmd
bad 125 '' timeout 1x true
bad 125 '' timeout -s NOSUCH 1 true
bad 125 '' timeout 1
