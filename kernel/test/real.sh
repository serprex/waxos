#!/bin/sh
# Tests the computer's own files, layers/os/real.wa, with k1 on Linux & real.wa, or in node & js/real.js: what the layers' tests don't reach.
# Those can use them too, with CPU=linux ./run.sh -l posix/test -r DIR:/tmp -- sh /test/run.sh
#   ./kernel/test/real.sh [wasm | waxos]      from the top dir. It builds the posix layer. wasm has k1 in node, & waxos has that in waxos on Linux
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
cpu=${1:-linux}
waxos() { CPU=$cpu timeout 60 ./run.sh -l posix "$@"; }
CPU=$cpu ./run.sh -n -l posix
cp out/waxos/posix/root/bin/cat "$d/bin/mycat"
# a tool of the waxwing layer
./boot/boot.sh boot/js/host.js out/boot
WAXBIN=out/boot/bin boot/js/host.js wa layers/waxwing/user/box.wa "$d/bin/box"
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
say box
mkdir -p /b/bin b1/b2
cp /bin/sh /bin/cat /bin/ls /b/bin/
echo b >b1/f
cp bin/box /bin/box
box -d b1 /b sh -c 'pwd; cat f ../in; ls ..; cd b2; pwd; cd ../../..; ls b1 2>&1' 2>&1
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
== box
T/a b/b1
b
cat: ../in: no such file or directory
b1
T/a b/b1/b2
ls: b1: no such file or directory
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

# not ERRNO DIR:AT: that can't be done, & then nothing runs. In waxos in waxos k1 has the dir by another name
not() {
	st=0
	waxos -r "$2" -- echo ran >"$t/have" 2>&1 || st=$?
	name=${2%%:*}
	[ $cpu != waxos ] || name=/real1
	[ "$st $(cat "$t/have")" = "1 k1: real $name: error $1" ] || bad "real files: -r $2 gave $st $(cat "$t/have")"
}
not 55 "$t/two:/bin"
not 54 "$t/two:/bin/sh/x"
echo "ok what can't be a real dir"

# all of / is real, but for /dev. A box can have a real / too
r="$t/r oot"
mkdir -p "$r"
cp -R out/waxos/posix/root/. "$r/"
cp "$d/bin/box" "$r/bin/"
mkdir -p "$r/b/bin" "$r/home/x"
cp "$r/bin/sh" "$r/bin/cat" "$r/bin/ls" "$r/b/bin/"
cat >"$r/run" <<'E'
pwd
ls -d /etc /dev /dev/null
cd /dev && pwd -P
ls -d ../etc
echo x >null
echo made >/home/made
rmdir /dev 2>&1
mv /dev /x 2>&1
mkdir /dev 2>&1
cd /home/x
echo in >f
for i in 1 2; do
	box -d . /b sh -c 'pwd; cat f; ls /; ls ../..; ls /home; cd /dev; pwd; : >null; cat /home/made ../run 2>&1; cd ..; pwd' 2>&1
done
printf '#!/bin/sh\necho one\n' >/bin/p
chmod +x /bin/p
p
printf '#!/bin/sh\necho two\n' >/bin/p
p
sleep 0.1
p
p
printf '#!/bin/sh\necho six\n' >/bin/p
p
E
{
	printf '%s\n' / /dev /dev/null /etc /dev ../etc 'rmdir: /dev: resource busy' 'mv: /dev: resource busy' 'mkdir: /dev: file exists'
	for i in 1 2; do printf '%s\n' /home/x in bin dev home bin dev home x /dev 'cat: /home/made: no such file or directory' 'cat: ../run: no such file or directory' /; done
	printf '%s\n' one two two two six
} >"$t/want"
waxos -r "$r:/" -- sh /run >"$t/have" 2>&1 || bad "real /: it ended with $?"
diff "$t/want" "$t/have" || bad "real /: that's not what it should write"
[ "$(cat "$r/home/made")" = made ] && [ "$(ls "$r/dev")" = "" ] || bad "real /: its files aren't as they should be"
echo "ok a real /"
