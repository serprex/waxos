# commands get the shell's fds 3 to 9, & pass on those they were given
ok 0 'a\n' sh -c 'echo a >fa; sh -c "cat <&3" 3<fa'
ok 0 'a\nb\n' sh -c 'echo a >fa; echo b >fb; sh -c "cat <&3; cat <&4" 3<fa 4<fb'
ok 0 'a\nb\n' sh -c 'echo a >fa; echo b >fb; exec 9<fa; cat <&9; exec 9<fb; sh -c "cat <&9"'
ok 0 'out\n' sh -c 'sh -c "echo out >&5" 5>fo; cat fo'
# names still open from the current dir
ok 0 'a\n' sh -c 'echo a >fa; cat fa 3<fa 4<fa'
ok 0 'a\nb\n' sh -c 'echo a >fa; echo b >fb; sh -c "cat fa; cat fb >fc; cat fc" 3<fa 4<fa 5<fa'
# the position is shared
ok 0 '1 2 3\n' sh -c 'printf "1\n2\n3\n" >fa; exec 3<fa; read a <&3; b=$(sh -c "read x <&3; echo \$x"); read c <&3; echo $a $b $c'
# closed ones aren't passed on
ok 1 '' sh -c 'echo a >fa; exec 3<fa; sh -c "cat <&3" 3<&- 2>/dev/null'
ok 0 'end\n' sh -c '{ sh -c "exec 3>&-; echo end >&2" 3>&1 >/dev/null; } 2>&1 | cat'
# a closed stdin or stdout can't be used, & that's an error, not end of file or a signal. The next file opened doesn't become it
bad 1 '' sh -c 'echo a >fa; cat fa >&-'
bad 1 '' sh -c 'echo a >fa; sh -c "cat fa" >&-'
bad 1 '' sh -c 'cat <&-'
bad 1 '' sh -c 'sh -c cat <&-'
bad 1 '' sh -c 'sh -c "cat <&0" <&-'
ok 0 'a\n' sh -c 'echo a >fa; cat fa <&-'
ok 0 'a\n' sh -c 'echo a >fa; cp fa fb >&-; cat fb'
ok 1 '' sh -c 'cat nosuch 2>&-'
# a subshell, a pipeline & $(..)
ok 0 'a\n' sh -c 'echo a >fa; (cat <&3) 3<fa'
ok 0 'a\n' sh -c 'echo a >fa; exec 3<fa; { cat <&3; } | cat'
ok 0 'a\n' sh -c 'echo a >fa; exec 3<fa; echo $(cat <&3)'
# through tools that run commands
ok 0 'a\n' sh -c 'echo a >fa; env sh -c "cat <&3" 3<fa'
ok 0 'a\n' sh -c 'echo a >fa; env -i PATH=/bin sh -c "cat <&3" 3<fa'
ok 0 'a\n' sh -c 'echo a >fa; echo "cat <&3" | xargs -I{} sh -c {} 3<fa'
ok 0 'a\n' sh -c 'echo a >fa; find fa -exec sh -c "cat <&3" \; 3<fa'
ok 0 'a\n' sh -c 'echo a >fa; awk "BEGIN { system(\"cat <&3\") }" 3<fa'
# a file as stdin or stdout is still that file
ok 0 'b\n' sh -c 'printf "a\nb\n" >fa; { read x; cat; } <fa'
ok 1 '' test -t 0 </dev/null
ok 0 '2\n' sh -c 'echo 1 >fa; sh -c "echo 2 >&1" >fa; cat fa'
# /dev/fd/N opens what fd N has open, at the same position
ok 0 'a\n' sh -c 'echo a | cat /dev/stdin'
ok 0 'a\n' sh -c 'echo a >fa; cat /dev/fd/3 3<fa'
filt='tail -n 1'
ok 0 'b\n' sh -c 'printf "a\nb\n" >fa; exec 3<fa; read x <&3; cat /dev/fd/3'
filt=
ok 0 'a\n' sh -c 'echo a | tee /dev/stderr 2>&1 >/dev/null'
ok 0 'a\nb\n' sh -c '{ echo a; echo b >/dev/stdout; } >fo; cat fo'
ok 0 'a\n' sh -c 'echo a >fa; mkdir fd.d; mv fa fd.d; exec 3<fd.d/fa; test -f /dev/fd/3 && cat /dev/fd/3'
ok 0 '' sh -c 'echo a | test -p /dev/stdin'
ok 0 '' test -c /dev/stdin </dev/null
ok 0 '/dev/fd/1\n' readlink /dev/stdout
# not open, not for that, or not a fd
bad 1 '' cat /dev/fd/9
ok 1 '' test -e /dev/fd/9
ok 1 '' test -e /dev/fd/00
ok 1 '' test -e /dev/fd/x
bad 1 '' sh -c 'echo a >fa; cat /dev/fd/3 3>>fa'
# nothing else goes in there
bad 1 '' mkdir /dev/fd/x
bad 1 '' rm -f /dev/fd/0
bad 1 '' sh -c 'echo a >fa; ln /dev/fd/3 fl 3<fa'
# what's done to its name is done to the file
ok 0 '' sh -c 'echo a >fa; chmod 600 fa; chmod 640 /dev/fd/3 3<fa; test "$(ls -l fa | cut -c 1-10)" = -rw-r-----'
# the shell's own redirects too, where its fds aren't the os's
ok 0 'a\nb\n' sh -c '{ echo a; echo b >/dev/fd/1; } >fo; cat fo'
ok 0 'a\nb\nc\n' sh -c 'exec 5>fo; echo a >&5; echo b >/dev/fd/5; echo c >>/dev/fd/5; cat fo'
ok 0 'a\n' sh -c 'echo a >fa; { read x </dev/stdin; echo $x; } <fa'
ok 0 '' sh -c '{ echo a >/dev/stderr; } 2>fo; test "$(cat fo)" = a'
ok 0 'hi\nend\n' sh -c 'echo "echo hi" >fa; { . /dev/stdin; } <fa; . /dev/fd/4 4<fa >/dev/null; echo end'
bad 1 '' sh -c '{ echo a >/dev/fd/7; }'
# awk opens the name as any other
ok 0 'b\n' sh -c 'printf "a\nb\n" >fa; { read x; awk 1 /dev/stdin; } <fa'
ok 0 'b\n' sh -c 'printf "a\nb\n" >fa; { read x; awk "BEGIN { while ((getline l < \"/dev/stdin\") > 0) print l }"; } <fa'
ok 0 'a\nb\nc\n' awk 'BEGIN { print "a"; print "b" >"/dev/stdout"; print "c" }'
# it can be run too, a script by its #! or as text
ok 7 '' sh -c 'printf "#!/bin/sh\nexit 7\n" >fa; chmod +x fa; exec 5<fa; /dev/fd/5'
ok 0 'x\n' sh -c 'exec 5</bin/echo; /dev/fd/5 x'
bad 127 '' sh -c '/dev/fd/9'
