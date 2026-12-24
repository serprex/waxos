#!/bin/sh
# Writes x86/ops.wa, linux/ops.wa, arm64/ops.wa & riscv/ops.wa from what's here. Only linux/ops.wa is in git, as k1 is built with it before
# it can run this. boot/k1.sh & kernel/tests/test.sh run this each time
#   sh kernel/ops/hex.sh HOST OUT     from the top dir, as boot.sh has them
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
out=$(cd "$2" && pwd)
# waxos has no mktemp
t=${TMPDIR:-/tmp}/ops.$$
mkdir "$t"
trap 'rm -rf "$t"' EXIT
for a in x86 linux arm64 riscv; do
	WAXBIN="$out/bin" "$host" wa kernel/ops/$a.wa "$t/$a"
	WAXBIN=$t "$host" $a <boot/hex.hex >"$t/$a.wa"
	# left as is if it's the same, as another build may be reading it
	cmp -s "$t/$a.wa" kernel/$a/ops.wa 2>/dev/null || cp "$t/$a.wa" kernel/$a/ops.wa
done
