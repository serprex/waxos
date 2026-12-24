#!/bin/sh
# Tests sockets to what's outside, os/net.wa, with k1 on Linux & in node: net.c in one waxos talks to net.c in another, by this computer's own
# address, so nothing leaves it. With musl-gcc Linux runs it too, to see that it's right. Without a network there's nothing to test
#   sh kernel/tests/net.sh [wasm]      from the top dir. It builds the posix-c-dev layer. wasm has only node
set -e
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
on=${1:-linux wasm}
cp kernel/tests/net.c "$t/"
for c in $on; do CPU=$c ./run.sh -n -l posix-c-dev; done
# at HOST CMD ..: in $t
at() {
	h=$1
	shift
	if [ "$h" = real ]; then (cd "$t" && timeout 60 "$@")
	else CPU=$h timeout 60 ./run.sh -q -l posix-c-dev -r "$t" -- "$@"; fi
}
at "${on%% *}" c17 -o net net.c
ip=$(at "${on%% *}" ./net addr) || { echo "no network, so nothing to test"; exit 0; }
real=
if [ -z "$1" ] && command -v musl-gcc >/dev/null; then
	musl-gcc -o "$t/real" "$t/net.c"
	real=real
fi
# pair SERVER CLIENT
pair() {
	s=net c=net
	[ "$1" != real ] || s=real
	[ "$2" != real ] || c=real
	p=p.$1.$2
	at "$1" sh -c "mkdir d$p && cd d$p && ../$s serve ../$p" >"$t/s$p" 2>&1 &
	n=0
	while [ ! -e "$t/$p" ] && [ $n -lt 400 ]; do sleep 0.05; n=$((n + 1)); done
	st=0
	read -r tcp udp <"$t/$p" && at "$2" ./$c talk "$ip" "$tcp" "$udp" >"$t/c$p" 2>&1 || st=$?
	wait $! || st=$?
	[ "$st" = 0 ] || { echo "$1 serves $2: it gave $st"; cat "$t/s$p" "$t/c$p"; return 1; }
	echo "ok $1 serves $2"
}
all=
for a in $on $real; do for b in $on $real; do
	pair $a $b &
	all="$all $!"
done; done
st=0
for p in $all; do wait $p || st=1; done
exit $st
