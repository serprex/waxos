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
