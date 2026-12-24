#!/bin/sh
# Tests the computer's own files, os/real.wa, with k1 on Linux & real.wa, or with node & js/real.js: what the layers' tests don't reach.
# Those can use them too, with CPU=linux ./run.sh -r DIR:/tmp -- sh /test/run.sh
# wasm has k1 in node, on js/real.js too. On Linux also run.sh -p
#   sh kernel/linux/test.sh [node | wasm]      from the top dir. It builds the posix layer, but for node ./run.sh -w has to have built its page
set -e
export LC_ALL=C
t=$(mktemp -d)
trap 'chmod 700 "$t/a b/shut" 2>/dev/null; rm -rf "$t"' EXIT
d="$t/a b"
mkdir -p "$d/bin" "$d/e" "$t/two"
echo out >"$t/out"
echo in >"$d/in"
ln -s "$t/out" "$d/away"
ln -s "$d/in" "$d/whole"
ln -s ../../.. "$d/e/up"
echo no >"$d/shut"
chmod 0 "$d/shut"
truncate -s 5000000000 "$d/large"
printf end >>"$d/large"
if [ "$1" = node ]; then
	who=node.js
	# -r DIR .. -- CMD ..
	waxos() {
		if [ "$3" = -r ]; then set -- "$1" "$2" "$3" "$4" out/web/posix/site/posix.tar.gz "$6" "$7"
		else set -- "$1" "$2" out/web/posix/site/posix.tar.gz "$4" "$5"; fi
		timeout 60 node js/node.js "$@"
	}
else
	who=k1
	cpu=${1:-linux}
	waxos() { CPU=$cpu timeout 60 ./run.sh "$@"; }
	CPU=$cpu ./run.sh -n
fi
cp out/waxos/posix/root/bin/cat "$d/bin/mycat"
printf '#!/bin/sh\necho script $1\n' >"$d/bin/s"

cat >"$d/run" <<'E'
say() { echo "== $1"; }
top=$PWD
say links
cat whole
cat away
cd e/up && /bin/pwd -P
cd "$top"
say "/ is ours"
ls -d /bin/sh ../..
say mode
stat=$(ls -l shut); echo "${stat%% *}"
[ "$(id -u)" = 0 ] && ls -l in | awk '{ print $3, $4 }'
say shut
cat shut 2>&1
say programs
bin/mycat in
PATH=$top/bin:$PATH
s x
mycat - <in
say "a program that's written over while it runs"
cp bin/mycat bin/c2
{ echo first; sleep 0.3; echo second; } | bin/c2 &
sleep 0.1
cp /bin/echo bin/c2
wait
bin/c2 third
say large
ls -l large | awk '{ print $5 }'
dd if=large bs=1000000 skip=5000 2>/dev/null; echo
say "between ours & real ones"
echo x >/tmp/x
mv /tmp/x x; cat x
mv x /tmp/y; cat /tmp/y
ln /tmp/y l 2>&1
ls x 2>&1
say "the dir itself"
mv "$top" /tmp/z 2>&1
rmdir "$top" 2>&1
say "open but gone"
echo gone >g
exec 3<g
mv in g
cat <&3
exec 3<&-
mv g in
say append
echo 1 >ap
{ echo 2; echo 3 >>ap; echo 4; } >>ap
cat ap
say "moved & removed dirs"
mkdir -p m/n
cd m/n
mv ../../m ../../m2
/bin/pwd -P
rmdir "$top/m2/n"
echo x 2>&1 >f
cd "$top"
say fifo
mkfifo ff
cat ff & echo through >ff; wait
say "made to be read only"
(umask 777; echo ro >ro)
ls -l ro | cut -c 1-10
say times
touch -t 200102030405.06 in
ls -l in | awk '{ print $6, $7, $8 }'
say two
echo two >/two/t
say outside
echo ask >asked
while [ ! -e told ]; do sleep 0.05; done
cat told
say end
E
# the other side of "outside"
(
	n=0
	while [ ! -e "$d/asked" ] && [ $n -lt 1000 ]; do sleep 0.05; n=$((n + 1)); done
	echo told >"$d/told.new"
	mv "$d/told.new" "$d/told"
) &
st=0
waxos -r "$t/two:/two" -r "$d" -- sh run >"$t/have" 2>&1 || st=$?
up=$(dirname "$t")
sed "s,$t,T,g; s,^$up\$,UP," "$t/have" >"$t/have2"
cat >"$t/want" <<'E'
== links
in
cat: away: no such file or directory
UP
== / is ours
../..
/bin/sh
== mode
----------
root root
== shut
cat: shut: permission denied
== programs
in
script x
in
== a program that's written over while it runs
first
second
third
== large
5000000003
end
== between ours & real ones
x
x
ln: l: cross-device link
ls: x: no such file or directory
== the dir itself
mv: T/a b: resource busy
rmdir: T/a b: resource busy
== open but gone
gone
== append
1
2
3
4
== moved & removed dirs
T/a b/m2/n
wash: f: no such file or directory
== fifo
through
== made to be read only
----------
== times
Feb 3 2001
== two
== outside
told
== end
E
bad() { echo "$*"; exit 1; }
diff "$t/want" "$t/have2" || bad "real files: that's not what it should write"
[ $st = 0 ] || bad "real files: it ended with $st"
[ "$(cat "$t/two/t")" = two ] || bad "real files: -r DIR:AT didn't write"
[ "$(tr '\n' ' ' <"$d/ap")" = "1 2 3 4 " ] || bad "real files: >> lost something"
[ "$(stat -c %a "$d/ro")" = 0 ] || bad "real files: a new file has the wrong mode"
echo "ok real files"

# not ERRNO DIR:AT: that can't be done, & then nothing runs
not() {
	st=0
	waxos -r "$2" -- echo ran >"$t/have" 2>&1 || st=$?
	[ "$st $(cat "$t/have")" = "1 $who: real ${2%%:*}: error $1" ] || bad "real files: -r $2 gave $st $(cat "$t/have")"
}
not 55 "$t/two:/bin"
not 54 "$t/two:/bin/sh/x"
not 10 "$t/two:/"
echo "ok what can't be a real dir"

[ -z "$1" ] || exit 0
# with perf the funcs are there too, but not all computers let us use it
st=0
# all funcs, as those looked for take little
TOP=1000 CPU=linux timeout 60 ./run.sh -p -- awk 'BEGIN { for (i = 0; i < 300000; i++) s = s % 7 "" i; exit 3 }' >"$t/have" 2>"$t/prof" || st=$?
[ $st = 3 ] || bad "profile: it ended with $st"
grep -q '^ *[1-9][0-9]*  help$' "$t/prof" || { cat "$t/prof"; bad "profile: no counts"; }
! grep "outside its module" "$t/prof" || bad "profile: the map is wrong"
if grep -q '^== funcs' "$t/prof"; then
	for f in k1:helped "awk:[a-z]"; do grep -q "%  .*$f" "$t/prof" || { cat "$t/prof"; bad "profile: no $f"; }; done
fi
echo "ok profile"
