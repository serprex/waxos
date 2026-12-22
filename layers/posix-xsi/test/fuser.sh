# pids differ, so the programs are found by what's open: P is one that's waiting
echo hi >f
mkdir d
cat >t.sh <<'X'
# $1 the file asked about, then how it's used
f=$1; shift
eval "$@" &
p=$!
sleep .3
fuser $o "$f" 2>err1 | tr ' ' '\n' | sed "s/^$p\$/P/" | grep -c P
sed "s/^$f: *//" err1
kill $p
X
ok 0 '1\n\n' sh t.sh f 'exec sleep 9 <f'
ok 0 '1\n\n' sh t.sh f 'exec sleep 9 3>>f'
ok 0 '0\n\n' sh t.sh f 'exec sleep 9 3<f 3<&-'
ok 0 '1\nc\n' sh t.sh d 'cd d; exec sleep 9'
ok 0 '1\n(root)\n' env o=-u sh t.sh f 'exec sleep 9 <f'
ok 0 '1\nc(root)\n' env o=-fu sh t.sh d 'cd d; exec sleep 9'
# one that waits in a read
mkfifo fifo
ok 0 '1\n\n' sh t.sh fifo 'exec cat <>fifo'
rm fifo
# all is on the file system of /, or has it as its root
ok 0 '1\n' sh -c 'fuser / 2>err1 | wc -w | awk "{ print (\$1 > 0) }"'
ok 0 '1\n' sh -c 'sleep 2 <f & fuser -c f 2>/dev/null | wc -w | awk "{ print (\$1 > 0) }"'
# both in one place
echo >g; echo >h
ok 0 'g: P\n' sh -c 'sleep 2 <g & sleep .3; fuser g 2>&1 | sed "s/ [0-9][0-9]*/ P/"'
ok 0 'h:\n' sh -c 'fuser h 2>&1'
bad 1 '' fuser nosuch
bad 2 '' fuser
bad 2 '' fuser -z f
