# ulimit, & what limits do
ok 0 'unlimited\nunlimited\n65536\n' sh -c 'ulimit; ulimit -Hv; ulimit -n'
ok 0 '10\n10\n10\n' sh -c 'ulimit 10; ulimit; ulimit -f; ulimit -H -f'
# a soft one alone can go up again, to the hard one
ok 0 '4\n9\n9\n' sh -c 'ulimit -f 9; ulimit -S -f 4; ulimit -f; ulimit -Hf; ulimit -Sf 9; ulimit -f'
bad 1 '9\n' sh -c 'ulimit -f 9; ulimit -S -f 10; r=$?; ulimit -f; exit $r'
bad 1 '' sh -c 'ulimit -n 100; ulimit -Hn 99'
ok 0 '7\nunlimited\n' sh -c 'ulimit -Sf 7; ulimit -f; ulimit -Sf unlimited; ulimit -f'
bad 1 '' sh -c 'ulimit -n unlimited'
ok 0 '7\n' sh -c 'ulimit -a | wc -l | tr -d " "'
ok 0 '1\n' sh -c 'ulimit -f 3; ulimit -a | grep -c "file size.*-f 3$"'
bad 2 '' sh -c 'ulimit -x'
bad 2 '' sh -c 'ulimit 12x'
bad 2 '' sh -c 'ulimit 1 2'
bad 2 '' sh -c 'ulimit -a 2'
# those it starts have them, & a subshell's are its own
ok 0 '5\n5\n6\n' sh -c 'ulimit -f 6; (ulimit -f 5; ulimit; sh -c ulimit); ulimit'
ok 0 'unlimited\n' env ulimit
# -f: what fits is written, & then comes XFSZ
ok 0 '153\n1024\n' sh -c 'sh -c "ulimit -f 2; exec cat /bin/sh" >/dev/null; sh -c "ulimit -f 2; exec cat /bin/sh >big"; echo $?; wc -c <big | tr -d " "'
ok 0 '512\n' sh -c '(ulimit -f 1; trap "" XFSZ; cat /bin/sh >big2 2>/dev/null); wc -c <big2 | tr -d " "'
# -n
bad 1 'ok\n' sh -c 'ulimit -n 9; sh -c "cat /dev/null" && echo ok; ulimit -n 3; cat /etc/passwd'
# -v & -d
double='BEGIN { s = "0123456789abcdef"; for (i = 0; i < 20; i++) s = s s; print length(s) }'
ok 0 '16777216\n' awk "$double"
bad 0 '' sh -c 'ulimit -v 8000; ! awk "$1"' sh "$double"
bad 0 '' sh -c 'ulimit -d 8000; ! awk "$1"' sh "$double"
# -s
deep='function f(n) { return n ? f(n - 1) + 1 : 0 } BEGIN { print f(20000) }'
ok 0 '20000\n' awk "$deep"
bad 0 '' sh -c 'ulimit -s 100; ! awk "$1"' sh "$deep"
# -t
ok 0 'unlimited\n1\n2\n' sh -c 'ulimit -t; ulimit -St 1; ulimit -t; ulimit -Ht 2; ulimit -Ht'
spin='BEGIN { while (1) n++ }'
ok 0 'XCPU\n' sh -c 'sh -c "ulimit -t 1; exec awk \"\$1\"" sh "$1" 2>/dev/null; kill -l $?' sh "$spin"
ok 0 'KILL\n' sh -c 'sh -c "trap \"\" XCPU; ulimit -t 1; exec awk \"\$1\"" sh "$1" 2>/dev/null; kill -l $?' sh "$spin"
