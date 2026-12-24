# jobs, fg & bg without a terminal. term has ^Z
ok 0 '[1] - Running sleep 0.3\n[2] + Running sleep 0.4\n' sh -c 'sleep 0.3 & sleep 0.4 & jobs; wait'
# the pid is the process group's
ok 0 '[1] + P Running sleep 0.3\n' sh -c 'sleep 0.3 & jobs -l | sed "s/$!/P/"; wait'
ok 0 'same\n' sh -c 'sleep 0.3 & [ "$(jobs -p)" = $! ] && echo same; wait'
ok 0 '[1] - Running sleep 0.3\n' sh -c 'sleep 0.3 & sleep 0.4 & jobs %1; wait'
ok 0 '[1] - Running sleep 0.3\n[2] + Running sleep 0.4\n' sh -c 'sleep 0.3 & sleep 0.4 & jobs %?0.3 %sleep\ 0.4; wait'
ok 0 'sleep 0.2\n' sh -c 'sleep 0.2 & fg'
ok 3 'sh -c "exit 3"\n' sh -c 'sh -c "exit 3" & fg %1'
# one that was told of is gone
ok 0 '[1] + Done sleep 0.1\n' sh -c 'sleep 0.1 & sleep 0.3; jobs; jobs'
ok 0 '[1] + Done(4) sh -c "exit 4"\n' sh -c 'sh -c "exit 4" & sleep 0.3; jobs'
# a stopped one
ok 0 '[1] + Stopped (SIGSTOP) sleep 0.4\n[1] + Running sleep 0.4\nended\n' sh -c 'sleep 0.4 & kill -STOP %1; sleep 0.1; jobs; bg >/dev/null; jobs; wait && echo ended'
ok 0 '143\n' sh -c 'sleep 9 & kill %1; wait %1; echo $?'
# with set -m a job is a process group: -pid is all of it, so neither sleep is left, & 0 is the caller's
ok 0 '143\n0\n' sh -c 'set -m; sh -c "sleep 8.76 & sleep 8.76" & sleep 0.2; kill -- -$!; wait $!; echo $?; sleep 0.1; ps -o args= | grep -c "^/bin/sleep 8.76" | tr -d " "'
ok 0 '143\n0\n' sh -c 'set -m; sh -c "sleep 8.75 & sleep 0.1; kill 0; echo no" & wait $!; echo $?; sleep 0.1; ps -o args= | grep -c "^/bin/sleep 8.75" | tr -d " "'
bad 1 '' sh -c 'fg'
bad 1 '' sh -c 'bg %3'
bad 1 '' sh -c 'jobs %nosuch'
ok 0 'jobs is a built-in\nfg is a built-in\nbg is a built-in\nfc is a built-in\n' sh -c 'type jobs fg bg fc'
