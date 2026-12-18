# WASI calls the tools don't use, through /test/wasitest, which writes the name of each check that fails
printf 'x\n' | ok 0 '' $root/test/wasitest
# the same when the fds its dirs have by default are taken
ok 0 '' sh -c 'echo a >wf; printf "x\n" | "$0" 3<wf 4>/dev/null 6<wf' $root/test/wasitest
# lengths & addresses past the end of memory end the program, & nothing else
for i in random randomend write writeend iovs read pread pwrite text module; do
	bad 1 '' $root/test/badcall $i </dev/null
done
ok 0 '' $root/test/badcall memread
ok 0 '' $root/test/badcall far
ok 0 '' sh -c '"$0" many >/dev/null' $root/test/badcall
# a command has a limit on its memory, but not in a browser
if [ ! -d /etc/waxos ] || [ -f /waxhost ]; then ok 0 '' $root/test/badcall grow; fi
