# sh's traps & signals
ok 0 'got\nafter\n' sh -c 'trap "echo got" USR1; kill -USR1 $$; echo after'
ok 0 'x 0\n' sh -c 'trap "echo x \$?" TERM; (exit 3); kill $$'
ok 0 '7\n' sh -c 'trap ":" HUP; f() { kill -HUP $$; return 7; }; f; echo $?'
# ignored, also by what it starts
ok 0 'a\n0\n' sh -c 'trap "" TERM; kill $$; echo a; sleep 0.2 & kill $!; wait $!; echo $?'
ok 143 '' sh -c 'trap "" TERM; trap - TERM; kill $$; echo no'
# one it was started to ignore can't be trapped
ok 0 'b\n' sh -c 'trap "" TERM; sh -c "trap \"echo no\" TERM; kill \$\$; echo b"'
# a caught one is back to the default in what it starts
ok 0 '143\n' sh -c 'trap ":" TERM; sleep 9 & kill $!; wait $!; echo $?'
ok 143 '' sh -c 'trap "echo no" TERM; exec sh -c "kill \$\$; echo no"'
# the trap runs once the command ends
ok 0 'c\nt\n' sh -c 'trap "echo t" USR1; (sleep 0.1; kill -USR1 $$) & sh -c "sleep 1; echo c"'
# but wait ends at once, with the signal's status
ok 0 't\n138\n' sh -c 'trap "echo t" USR1; sleep 9 & p=$!; (sleep 0.1; kill -USR1 $$) & wait $p; echo $?; kill $p'
ok 0 't\n138\n' sh -c 'trap "r=\$?; echo t" USR1; sleep 1 & (sleep 0.1; kill -USR1 $$) & wait; echo $?'
# as does read. We have the FIFO open for writing too, so it can't end before the signal comes
ok 0 't\n138\n' sh -c 'mkfifo trap.f; trap "echo t" USR1; exec 3<>trap.f; (sleep 0.1; kill -USR1 $$) & read x <&3; echo $?; rm trap.f'
# in a loop with only builtins
ok 5 '' sh -c 'trap "exit 5" TERM; (sleep 0.1; kill $$) & while :; do :; done'
ok 0 'out\n' sh -c 'trap "break" TERM; (sleep 0.1; kill $$) & while :; do :; done; echo out'
# EXIT runs when a trap exits
ok 4 't\nbye\n' sh -c 'trap "echo bye" EXIT; trap "echo t; exit 4" TERM; kill $$; echo no'
# ^C isn't for what runs with &
ok 0 '0\n' sh -c 'sleep 0.3 & kill -INT $!; kill -QUIT $!; wait $!; echo $?'
ok 0 "trap -- 'x' INT\n" sh -c 'trap x INT; trap'
# an interactive shell doesn't end by these
ok 0 '1\n2\n' sh -c 'printf "%s\n" "kill \$\$" "echo 1" "kill -QUIT \$\$" "echo 2" | sh -i 2>/dev/null'
# & INT ends the line, with status 130
ok 0 '130\n' sh -c 'printf "%s\n" "kill -INT \$\$; echo no" "echo \$?" | sh -i 2>/dev/null'
# $PPID
ok 0 'same\n' sh -c 'sh -c "echo \$PPID" >trap.p; [ $(cat trap.p) = $$ ] && echo same; rm trap.p'
ok 0 '0\n' sh -c 'a=$PPID; (exit $((a - PPID))); echo $?'
# variables whose names start with letters like c or a don't make others read only or exported in ( )
ok 0 '2\nunset\n' sh -c 'cx=5; x=1; aFOO=1; FOO=2; (x=2; echo $x; sh -c "echo \${FOO-unset}")'
# CHLD comes when one we started ends, as echo does too, but those its trap starts don't have it run again
ok 0 'c\na\n' timeout 5 sh -c 'trap "sleep 0; echo c" CHLD; sleep 0.1; trap - CHLD; echo a'
ok 0 'c\n3\nc\n' timeout 5 sh -c 'trap "echo c" CHLD; (exit 3) & wait $!; echo $?'
ok 0 'c\n' timeout 5 sh -c 'trap "/bin/echo c; exit" CHLD; sleep 0.1 & while :; do :; done'
# a write to a pipe nobody reads ends a command, & quietly
ok 0 '141\n' sh -c '{ { sleep 0.1; /bin/echo a; echo $? >&2; } | :; } 2>&1'
ok 0 '141\n' sh -c 'set -o pipefail; { sleep 0.1; cat /bin/sh; } | :; echo $?'
# but it's an error when that's ignored
bad 0 'on\n' sh -c 'trap "" PIPE; { sleep 0.1; /bin/echo a; } | :; echo on'
# a long one, which a subshell lists too
ok 0 '5000\n5000\n' sh -c 'a=$(printf "%05000d" 0); trap ": $a; echo \${#a}" EXIT; b=$(trap); b=${b#*: }; b=${b%%;*}; echo ${#b}'
