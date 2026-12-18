# WASI calls the tools don't use, through /test/wasitest, which writes the name of each check that fails
printf 'x\n' | ok 0 '' $root/test/wasitest
# the same when the fds its dirs have by default are taken
ok 0 '' sh -c 'echo a >wf; printf "x\n" | "$0" 3<wf 4>/dev/null 6<wf' $root/test/wasitest
