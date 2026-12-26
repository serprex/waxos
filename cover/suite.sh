#!/bin/sh
# Runs k1's & the layers' tests from no marks, & writes out/cover/coverage.html, see run.sh. Candles' tests are left out,
# & so is kernel/test/prof.sh, as run.sh -p has a k1 without marks
#   ./cover/suite.sh               on linux
#   CPU=x86 ./cover/suite.sh       or arm64, riscv & wasm. What others left is still in the page
# All of them run even if some fail. Those that did are listed at the end, & it exits with 1
cd "$(dirname "$0")/.." || exit
export CPU=${CPU:-linux}
if [ "$1" != marked ]; then
	rm -f "out/cover/$CPU/marks"
	exec ./cover/run.sh ./cover/suite.sh marked
fi
failed=
try() {
	echo "== $*"
	"$@" || failed="$failed
$*"
}
try ./kernel/test/test.sh $CPU
case $CPU in x86 | linux | wasm) try ./kernel/test/os.sh $CPU ;; esac
case $CPU in
linux) try ./kernel/test/real.sh; try ./kernel/test/net.sh ;;
wasm) try ./kernel/test/real.sh wasm; try ./kernel/test/net.sh wasm ;;
*) try ./kernel/test/net.sh $CPU ;;
esac
try ./kernel/test/last.sh $CPU
# dev.sh uses what this builds
try ./run.sh -n
try ./kernel/test/dev.sh $CPU
for l in posix posix-sw-dev posix-c-dev posix-upe posix-xsi posix-xsi-dev waxwing; do
	try ./run.sh -l $l/test
done
[ -z "$failed" ] || { echo "cover/suite.sh: these failed:$failed" >&2; exit 1; }
