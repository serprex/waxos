#!/bin/sh
# Tests run.sh -p, which is only on Linux: linux/prof.sh & linux/prof.wa
#   ./kernel/test/prof.sh      from the top dir. It builds the posix layer
set -e
export LC_ALL=C
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
bad() { echo "$*"; exit 1; }
CPU=linux ./run.sh -n -l posix
# with perf the funcs are there too, but not all computers let us use it
st=0
# all funcs, as those looked for take little
TOP=1000 CPU=linux timeout 60 ./run.sh -q -l posix -p -- awk 'BEGIN { for (i = 0; i < 300000; i++) s = s % 7 "" i; exit 3 }' >"$t/have" 2>"$t/prof" || st=$?
[ $st = 3 ] || bad "profile: it ended with $st"
grep -q '^ *[1-9][0-9]*  help$' "$t/prof" || { cat "$t/prof"; bad "profile: no counts"; }
! grep "outside its module" "$t/prof" || bad "profile: the map is wrong"
if grep -q '^== funcs' "$t/prof"; then
	for f in k1:helped "awk:[a-z]"; do grep -q "%  .*$f" "$t/prof" || { cat "$t/prof"; bad "profile: no $f"; }; done
	sed -n "/^== hot/,/^== counts/p" "$t/prof" | grep -q "%  awk:.*, after" || { cat "$t/prof"; bad "profile: nothing got hot"; }
fi
echo "ok profile"
