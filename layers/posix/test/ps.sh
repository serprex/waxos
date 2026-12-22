ok 0 'PID TTY TIME CMD\n' sh -c 'ps | head -n 1 | sed "s/TT /TTY/; s/  */ /g; s/^ //"'
ok 0 'UID PID PPID C STIME TT TIME CMD\n' sh -c 'ps -f | head -n 1 | sed "s/  */ /g; s/^ //; s/ $//"'
ok 0 '/bin/sleep 9\n' sh -c 'sleep 9 & sleep 0.2; ps -p $! -o args=; kill $!'
ok 0 '/bin/sleep\n' sh -c 'sleep 9 & sleep 0.2; ps -p $! -o comm=; kill $!'
ok 0 'yes\n' sh -c 'sleep 9 & p=$(ps -p $! -o ppid=); [ $p = $$ ] && echo yes; kill $!'
# columns' titles
ok 0 'x y,z\n' sh -c 'ps -o "user=x" -o "group=y,z" | head -n 1 | sed "s/  */ /g"'
ok 0 'root root 0\n' sh -c 'ps -p $$ -o user= -o group= -o nice= | sed "s/  */ /g"'
# a loop uses CPU time, a sleep doesn't
ok 0 '1 0\n' sh -c 'while :; do :; done & a=$!; sleep 9 & b=$!; sleep 1.3; echo $(ps -p $a -o time= | sed "s/.*0//") $(ps -p $b -o time= | sed "s/.*:0//"); kill $a $b'
# the time since it started
ok 0 '00:01\n' sh -c 'sleep 9 & sleep 1.2; ps -p $! -o etime= | tr -d " "; kill $!'
# a subshell's text is there without the shell's variables
ok 0 '0\n1\n' sh -c 'v=secret1; (sleep 1; :) & sleep 0.2; ps -p $! -o args= | grep -c secret1 | tr -d " "; ps -p $! -o args= | grep -c "sleep 1" | tr -d " "; kill -- -$!'
ok 1 '' ps -p 999999 -o pid=
ok 0 '' ps -u nosuch -o pid=
bad 2 '' ps -o nosuch
bad 2 '' ps -Z
