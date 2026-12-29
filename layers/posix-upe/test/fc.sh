# types lines at an interactive sh, without its prompts
rm -f hist
cat >fct <<'X'
printf '%s\n' "$@" >typed
HISTFILE=hist sh -i <typed 2>/dev/null
X
ok 0 'a\nb\n1\techo a\n2\techo b\n' sh fct 'echo a' 'echo b' 'fc -l'
# the next one has what was typed before
ok 0 '\techo a\n\techo b\n' sh fct 'fc -ln 1 2'
rm -f hist
ok 0 'a\nb\n2\techo b\n1\techo a\n' sh fct 'echo a' 'echo b' 'fc -lr 1 2'
rm -f hist
ok 0 'one\ntwo\necho two\ntwo\necho one\none\n' sh fct 'echo one' 'echo two' 'fc -s' 'fc -s echo\ o'
rm -f hist
ok 0 'one two\necho 1 two\n1 two\n' sh fct 'echo one two' 'fc -s one=1'
rm -f hist
# an editor changes the text, then it's run
printf '#!/bin/sh\nsed s/x/y/ "$1" >fc.new; cat fc.new >"$1"\n' >fced
chmod +x fced
ok 0 'x\necho y\ny\n1\techo x\n2\techo y\n' sh fct 'echo x' 'fc -e ./fced' 'fc -l'
rm -f hist
ok 0 'x\necho y\ny\n' sh fct 'echo x' 'FCEDIT=./fced fc'
rm -f hist
# HISTSIZE keeps the last ones, & a command of many lines is one
ok 0 '1\n2\n3\n1\tfor i in 1 2 3\n\tdo echo $i\n\tdone\n' sh fct 'for i in 1 2 3' 'do echo $i' 'done' 'fc -l'
rm -f hist
bad 2 '' sh -c 'fc -l -z'
# its file is a new one in TMPDIR, whatever the dir's name & what's there already, & is gone after
mkdir "f'c d"
for p in 1 2 3 4 5 6 7 8 9; do echo old >"f'c d/fc.$p.0"; done
ok 0 'x\necho y\ny\n' sh -c "TMPDIR=\"f'c d\" sh fct 'echo x' 'fc -e ./fced'"
ok 0 'old\n9\n' sh -c "cat \"f'c d\"/* | uniq; ls \"f'c d\" | wc -l | tr -d ' '"
rm -f hist
# the history & the file fc makes can be large
(i=0; x=$(printf '%0200d' 0); while [ $i -lt 1000 ]; do echo "echo $i $x"; i=$((i + 1)); done) >hist
ok 0 '1000\n' sh -c 'HISTSIZE=5000 HISTFILE=hist sh -i 2>/dev/null <<E | wc -l | tr -d " "
fc -ln 1 1000
E'
rm -f hist
