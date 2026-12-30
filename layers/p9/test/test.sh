#!/bin/sh
# Tests layers/p9: Plan 9's calls, by a program that makes them, & how the system starts & ends
#   ./layers/p9/test/test.sh [linux wasm x86 arm64 riscv waxos ..]     from the top dir. The first 3 if none is given
set -e
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
bad=0
# want STATUS TEXT [FLAG ..] -- CMD ..: how it has to end, & the last it says. It reads $t/in
want() {
	st=$1 text=$2 got=0
	shift 2
	timeout 60 ./run.sh -q -l p9/test "$@" <"$t/in" >"$t/out" 2>&1 || got=$?
	have=$(tr -d '\r' <"$t/out" | tail -n 1)
	[ "$got $have" = "$st $text" ] || { echo "$CPU: $* ended with $got, & said: $have"; bad=1; }
}
for CPU in ${*:-linux wasm x86}; do
	export CPU
	: >"$t/in"
	./run.sh -n -l p9/test
	for i in p9 ns mnt thread; do want 0 ok -- /bin/$i-test; done
	want 0 init
	want 3 '' -- p9-test three
	want 0 '' -- script two
	want 127 "p9: '/bin/none' file does not exist" -- none
	want 1 '/bin/p9-test: wasm trap: unreachable' -- /bin/p9-test trap
	# QEMU's serial port isn't stdin
	case $CPU in linux | wasm)
		printf 'one\ntwo\n' >"$t/in"
		want 0 two -- p9-test echo ;;
	esac
	[ $bad = 1 ] || echo "ok $CPU p9"
done
exit $bad
