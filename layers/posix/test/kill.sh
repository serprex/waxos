# kill, & what signals do to commands that wait or run
ok 0 '143\n' sh -c 'sleep 9 & kill $!; wait $!; echo $?'
ok 0 '137\n' sh -c 'sleep 9 & kill -9 $!; wait $!; echo $?'
ok 0 '129\n' sh -c 'sleep 9 & kill -s HUP $!; wait $!; echo $?'
ok 0 '138\n' sh -c 'sleep 9 & kill -SIGUSR1 -- $!; wait $!; echo $?'
ok 0 '143\n' sh -c 'sleep 9 & kill %1; wait $!; echo $?'
# by a file of that name
ok 0 '143\n' sh -c 'sleep 9 & env kill $!; wait $!; echo $?'
# one in a loop, in wasm all the time
ok 0 '143\n' sh -c 'awk "BEGIN { for (;;) i++ }" & sleep 0.1; kill $!; wait $!; echo $?'
ok 0 '143\n' sh -c 'while :; do :; done & sleep 0.1; kill $!; wait $!; echo $?'
# one that waits for a pipe to have something, or room. It has a name of its own, as other tests run cat at the same time
cp /bin/cat killcat
ok 0 '143\n' sh -c 'sleep 9 | ./killcat & sleep 0.1; for p in $(ps -o pid= -o comm= | awk "/killcat/ { print \$1 }"); do kill $p; done; wait $!; echo $?'
ok 0 '143\n' sh -c './killcat /dev/zero | sleep 9 & sleep 0.3; kill $(ps -o pid= -o comm= | awk "/killcat/ { print \$1 }"); kill -- -$!; wait $!; echo $?'
# for the other end of a fifo to open, or something in it
ok 0 '143\n' sh -c 'mkfifo kill.f; cat kill.f & sleep 0.1; kill $!; wait $!; echo $?; rm kill.f'
ok 0 '143\n' sh -c 'mkfifo kill.g; cat kill.g & exec 3>kill.g; sleep 0.1; kill $!; wait $!; echo $?; rm kill.g'
# for a command
ok 0 '143\n' sh -c 'sh -c "sleep 9; :" & sleep 0.1; kill -- -$!; wait $!; echo $?'
# 0 only looks
ok 0 '0\n1\n' sh -c 'sleep 9 & kill -0 $!; echo $?; kill $!; wait $!; kill -0 $! 2>/dev/null; echo $?'
# -pid is also all it started: neither sleep is left
ok 0 '0\n' sh -c 'sh -c "sleep 8.76 & sleep 8.76" & sleep 0.2; kill -- -$!; wait $!; sleep 0.1; ps -o args= | grep -c "^/bin/sleep 8.76" | tr -d " "'
# stopped & going on again
ok 0 'T\n0\n' sh -c 'sleep 0.2 & kill -STOP $!; sleep 0.4; kill -0 $! && echo T; kill -CONT $!; wait $!; echo $?'
ok 0 '137\n' sh -c 'sleep 9 & kill -STOP $!; kill -KILL $!; wait $!; echo $?'
# itself
ok 143 '' sh -c 'kill $$; echo no'
ok 143 '' sh -c 'kill 0; echo no'
# CHLD, URG & WINCH do nothing
ok 0 'ok\n' sh -c 'kill -CHLD $$; kill -URG $$; kill -WINCH $$; echo ok'
ok 0 'TERM\nHUP\nKILL\n' sh -c 'kill -l 143; kill -l 1; kill -l 9'
ok 0 '31\nHUP\n' sh -c 'kill -l | wc -l | tr -d " "; kill -l | head -n 1'
bad 1 '' kill 999999
bad 2 '' kill
bad 2 '' kill -NOSUCH 1
bad 2 '' kill -99 1
bad 1 '' kill x
bad 1 'ok\n' sh -c 'kill -0 999999; r=$?; echo ok; exit $r'
