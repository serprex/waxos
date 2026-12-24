# WASI calls the tools don't use, through /test/wasitest, which writes the name of each check that fails
printf 'x\n' | ok 0 '' /test/wasitest
# the same when the fds its dirs have by default are taken
ok 0 '' sh -c 'echo a >wf; printf "x\n" | "$0" 3<wf 4>/dev/null 6<wf' /test/wasitest
# lengths & addresses past the end of memory end the program, & nothing else
for i in random randomend write writeend iovs read pread pwrite text module; do
	bad 1 '' /test/badcall $i </dev/null
done
ok 0 '' /test/badcall memread
ok 0 '' /test/badcall far
ok 0 '' sh -c '"$0" many >/dev/null' /test/badcall
