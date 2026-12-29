# many args, & long ones. l N WIDTH writes N of them
l() { awk -v n=$1 -v w=$2 'BEGIN { for (i = 1; i <= n; i++) printf "%0*d%s", w, i, i < n ? " " : "\n" }'; }
for c in '1100 5' '900 110' '900 200' '5000 8'; do
	/bin/echo $(l $c) | cksum >got
	l $c | cksum >sum
	ok 0 '' cmp got sum
done
ok 0 '20000 20000\n' sh -c 'for a; do :; done; echo $# $a' sh $(l 20000 1)
# commands' output & a subshell's text, which are read where sh had its args
ok 0 '319999\n' sh -c 'x=$(awk "BEGIN { for (i = 0; i < 5000; i++) printf \"%063d\n\", i }"); echo ${#x}'
ok 0 '319999 5\n' sh -c 'x=$(awk "BEGIN { for (i = 0; i < 5000; i++) printf \"%063d\n\", i }"); y=5; (echo ${#x} $y)'
ok 0 '2559999\n' sh -c 'x=$(awk "BEGIN { for (i = 0; i < 40000; i++) printf \"%063d\n\", i }"); echo ${#x}'
mkdir many
(cd many && for i in $(l 1100 5); do : >$i; done)
ok 0 '1100\n' sh -c 'ls many | wc -l | tr -d " "'
ok 0 '' sh -c 'cd many && rm "$@"' sh $(l 1100 5)
ok 0 '' ls many
# reading files doesn't go over their names
echo x >f
p=$(printf '%090d' 0 | sed 's|0|./|g')f
ok 0 '900\n' sh -c 'cat "$@" | wc -l | tr -d " "' sh $(l 900 1 | sed "s|[0-9][0-9]*|$p|g")
ok 0 '900 total\n' sh -c 'wc -l "$@" | tail -n 1 | tr -s " " | sed "s/^ //"' sh $(l 900 1 | sed "s|[0-9][0-9]*|$p|g")
