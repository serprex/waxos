#!/bin/sh
# Tests sockets to what's outside, layers/os/net.wa, with k1 on Linux, in node, & in waxos on Linux: net.c in one waxos talks to net.c in another, by this computer's own
# address, so nothing leaves it. With musl-gcc Linux runs it too, to see that it's right. Without a network there's nothing to test
# Then the same with waxos in QEMU, whose TCP/IP is layers/os/ip.wa & layers/os/tcp.wa, on one side or both
#   ./kernel/test/net.sh [wasm | waxos | [x86] [arm64] [riscv]]      from the top dir. It builds the posix-c-dev layer. wasm has only node, waxos only that, & the others only QEMU
set -e
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
cp kernel/test/net.c "$t/"
# vm CPU FORWARD ARG ..: net in QEMU, which can't see $t, so it gets the source as an arg
vm() {
	a=$1 f=$2
	shift 2
	CPU=$a HOSTFWD=$f timeout 120 ./run.sh -q -l posix-c-dev -- sh -c 'cd /tmp && printf "%s\n" "$1" >net.c && shift && c17 -o net net.c && ./net "$@"' sh "$(cat "$t/net.c")" "$@" </dev/null
}
# far CPU SERVER CLIENT PORT: each side is vm, which is QEMU with that CPU, or real
far() {
	o=$t/$1.$2.$3 more=
	if [ $2 = vm ]; then vm $1 ",hostfwd=tcp:127.0.0.1:$4-:7,hostfwd=udp:127.0.0.1:$4-:7" serve ports 7 >"$o.s" 2>&1 & more=forwarded
	else (mkdir "$o" && cd "$o" && timeout 120 ../real serve ports $4) >"$o.s" 2>&1 & fi
	n=0
	until grep -q serving "$o.s" || [ $n -ge 1200 ]; do sleep 0.05; n=$((n + 1)); done
	st=0
	if [ $3 = vm ]; then vm $1 "" talk 10.0.2.2 $4 $4 10.0.2.15 $more >"$o.c" 2>&1 || st=$?
	else timeout 120 "$t/real" talk 127.0.0.1 $4 $4 127.0.0.1 $more >"$o.c" 2>&1 || st=$?; fi
	wait $! || st=$?
	[ $st = 0 ] || { echo "$2 serves $3 with QEMU on $1: it gave $st"; cat "$o.s" "$o.c"; return 1; }
	echo "ok $2 serves $3 with QEMU on $1"
}
# fars CPU ..
fars() {
	for c in "$@"; do CPU=$c ./run.sh -n -l posix-c-dev; done
	# below 32768, where Linux starts to give ports to what connects
	port=$((20000 + $$ % 1400 * 9))
	real=
	if command -v musl-gcc >/dev/null; then
		musl-gcc -o "$t/real" "$t/net.c"
		real=1
	fi
	all=
	for c in "$@"; do
		far $c vm vm $port & all="$all $!"
		if [ -n "$real" ]; then
			far $c vm real $((port + 1)) & all="$all $!"
			far $c real vm $((port + 2)) & all="$all $!"
		fi
		port=$((port + 3))
	done
	st=0
	for p in $all; do wait $p || st=1; done
	return $st
}
case $1 in x86 | arm64 | riscv) fars "$@"; exit ;; esac
on=${1:-linux wasm waxos}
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
[ -n "$1" ] || fars x86 arm64 riscv || st=1
exit $st
