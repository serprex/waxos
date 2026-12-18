# exec runs a command in the shell's place: what it keeps & what it changes
ok 0 'a b\n' sh -c 'exec sh -c "echo a b"; echo no'
ok 7 '' sh -c 'exec sh -c "exit 7"; echo no'
ok 0 '1\n' sh -c 'sh -c "echo \$\$; exec sh -c \"echo \\\$\\\$\"" >fp; sort -u fp | wc -l | tr -d " "'
ok 0 '1\n' sh -c 'sh -c "echo \$\$; exec env sh -c \"echo \\\$\\\$\"" >fp; sort -u fp | wc -l | tr -d " "'
ok 0 '0077\n/exd\n' sh -c 'mkdir -p exd; cd exd; umask 077; exec sh -c "umask; pwd | sed s,.*/,/,"'
ok 0 'v\n' sh -c 'x=v exec sh -c "echo \$x"'
# fds: redirects, those open before, & a pipe whose reader must see its end
ok 0 'a\n' sh -c 'echo a >fa; exec 3<fa; exec cat <&3'
ok 0 'a\n' sh -c 'echo a >fa; exec sh -c "cat <&5" 5<fa'
ok 0 'x\n' sh -c 'sh -c "exec echo x" | cat'
ok 0 'x\n' sh -c 'sh -c "exec sh -c \"exec >&-; sleep 0.1; echo x >&2\"" 2>&1 | cat'
# scripts, & what can't be run
ok 0 'hi a\n' sh -c 'printf "#!/bin/sh\necho hi \$1\n" >exs; chmod +x exs; exec ./exs a'
bad 126 '' sh -c 'printf "#!/bin/nosuch\n" >exs; chmod +x exs; exec ./exs; echo no'
# what waxhost says of them goes to the command's own stderr
ok 0 '1\n' sh -c 'echo junk >exj; chmod +x exj; ./exj 2>exe; [ -s exe ]; echo $((! $?))'
bad 127 '' sh -c 'exec nosuchcmd; echo no'
bad 127 '' env nosuchcmd
# one that execs itself many times
ok 0 'end\n' sh -c 'echo "[ \$1 = 0 ] && { echo end; exit; }; exec sh exn \$((\$1 - 1))" >exn; sh exn 100'
# commands started before it can be waited for after
ok 0 '' sh -c 'sh -c "exit 7" & exec "$0" kid' $root/test/wasitest
