# sh has no limits but memory: names, variables, functions, words, & commands past what fixed tables would hold
mkdir many
(cd many && i=0; while [ $i -lt 20000 ]; do echo x >f$i; i=$((i + 1)); done)
ok 0 '20000 f0 f9999\n' sh -c 'cd many; set -- *; echo $# $1 ${20000}' sh
ok 0 '20000\n' sh -c 'cd many; n=0; for f in *; do n=$((n + 1)); done; echo $n'
ok 0 '100000 100000\n' sh -c 'set -- $(awk "BEGIN { for (i = 1; i <= 100000; i++) print i }"); shift 99999; x=$1; set -- $x $x; echo $*'
# 1 MB of variables, & one of 4 MB, with more to do after that
ok 0 'v999 1000 1048576\n' sh -c '
	k=$(printf "%01024d" 0); i=0; while [ $i -lt 1024 ]; do eval "v$i=\$k"; i=$((i + 1)); done
	x=; i=0; while [ $i -lt 1024 ]; do eval "x=\$x\$v$i"; i=$((i + 1)); done
	v999=v999; echo $v999 1000 ${#x}'
ok 0 '4194304\n' sh -c 'x=0123456789abcdef; for i in 1 2 3 4 5 6 7 8 9; do x=$x$x$x$x; [ ${#x} = 4194304 ] && break; done; echo ${#x}'
# a function of 1 MB, its text read from a file, & defined again & again
awk 'BEGIN { print "f() {"; for (i = 0; i < 30000; i++) print ": a line of a long function " i; print "echo end $1"; print "}"; print "f 1"; print "unset -f f"; print "f() { echo $1; }"; print "f 2" }' >long
ok 0 'end 1\n2\n' sh long
ok 0 'end 1\n2\n' sh -c '. ./long'
ok 0 'end 1\n2\n' sh -c 'eval "$(cat long)"'
ok 0 '2000 x\n' sh -c 'i=0; while [ $i -lt 2000 ]; do eval "f() { x=$i; g$i() { :; }; }"; f; i=$((i + 1)); done; f() { unset -f f; echo $i x; }; f'
# commands of a pipeline, nesting, here-docs, aliases, redirects & traps
ok 0 'x\n' sh -c "echo x $(awk 'BEGIN { for (i = 0; i < 50; i++) printf "| cat " }')"
ok 0 '500\n' sh -c 'f() { [ $1 = 500 ] && echo $1 || f $(($1 + 1)); }; f 1'
awk 'BEGIN { print "cat <<E | wc -c"; for (i = 0; i < 40000; i++) print "$x a line of a here-doc"; print "E" }' >doc
ok 0 '880000\n' sh -c '. ./doc | tr -d " "'
awk 'BEGIN { for (i = 0; i < 3000; i++) print "alias a" i "=\"echo " i "\""; for (i = 0; i < 9; i++) printf "a%d; ", i * 300; print "" }' >al
ok 0 '0\n300\n600\n900\n1200\n1500\n1800\n2100\n2400\n' sh al
ok 0 '10000\n' sh -c "trap 'echo \${#x}; : $(printf '%05000d' 0)' EXIT; x=$(printf '%010000d' 0)"
# read takes long lines
ok 0 '300000\n' sh -c 'awk "BEGIN { for (i = 0; i < 30000; i++) printf \"0123456789\"; print \"\" }" | { read -r x; echo ${#x}; }'
# with little memory what needs more fails & says so. A shell that isn't interactive ends then, but not the one that started it
grow='x=0123456789abcdef; while :; do x=$x$x; done; echo no'
bad 2 '' sh -c "ulimit -v 4096; $grow"
ok 0 '2\nstill here\n' sh -c "(ulimit -v 4096; $grow) 2>e; echo \$?; echo still here"
ok 0 'trapped\n2\n' sh -c "(ulimit -v 4096; trap 'echo trapped' EXIT; $grow) 2>e; echo \$?"
# an interactive one goes on with the next line
printf '%s\n' 'PS1= PS2=' 'ulimit -v 4096' 'f() { while :; do x=$x$x; done; }' 'x=0123456789abcdef' 'f' 'echo $? ${#1}' 'x=' 'set -- $(cat /etc/passwd)' '[ $# -gt 0 ] && echo fine' 'exit 3' >in
ok 3 '2 0\nfine\n' sh -c 'sh -i <in 2>e'
ok 0 1 sh -c 'grep -c "out of memory" e | tr -d "\n"'
