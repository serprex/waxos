#!/bin/sh
# Tests that k1 runs another os than layers/os, with a module of its own & without most of what that has. Not in waxos, as tinyos can't run sh
#   ./layers/tinyos/test/test.sh [linux wasm x86 arm64 riscv waxos ..]     from the top dir. The first 3 if none is given
set -e
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
bad=0
# want STATUS TEXT [FLAG ..] -- CMD ..: how it has to end, & the last it says
want() {
	st=$1 text=$2 got=0
	shift 2
	timeout 60 ./run.sh -q -l tinyos/test "$@" </dev/null >"$t/out" 2>&1 || got=$?
	have=$(tr -d '\r' <"$t/out" | tail -n 1)
	[ "$got $have" = "$st $text" ] || { echo "$CPU: $* ended with $got, & said: $have"; bad=1; }
}
for CPU in ${*:-linux wasm x86}; do
	export CPU
	./run.sh -n -l tinyos/test
	want 3 hi -- /bin/tiny-test
	want 1 "/bin/tiny-test: fork isn't done yet" -- /bin/tiny-test a
	want 4 '' -- /bin/tiny-test a b
	want 127 'tiny: no such program' -- /bin/none
	# it has no use for the computer's own files
	case $CPU in linux | wasm) want 1 "k1: real $t: error 52" -r "$t" -- /bin/tiny-test ;; esac
	[ $bad = 1 ] || echo "ok $CPU tinyos"
done
exit $bad
