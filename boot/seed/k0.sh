#!/bin/sh
# Writes each CPU's k0.w0 from its k0.wa. Only x86/k0.w0 is in git, as k1 is built with it before it can run this.
# boot/k1.sh & the tests that boot run this each time
#   sh boot/seed/k0.sh HOST OUT      from the top dir, as boot.sh has them
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
out=$(cd "$2" && pwd)
d=boot/seed
# waxos has no mktemp
t=${TMPDIR:-/tmp}/k0.$$
mkdir "$t"
trap 'rm -rf "$t"' EXIT
for a in x86 arm64 riscv; do
	WAXBIN="$out/bin" "$host" wa $d/$a/k0.wa "$t/k0"
	WAXBIN=$t "$host" k0 <boot/hex.hex >"$t/k0.w0"
	# left as is if it's the same, as another build may be reading it
	cmp -s "$t/k0.w0" $d/$a/k0.w0 2>/dev/null || cp "$t/k0.w0" $d/$a/k0.w0
done
