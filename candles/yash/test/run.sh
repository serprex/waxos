#!/bin/sh
# Runs yash's own tests of POSIX, less those that need a terminal
#   sh candles/yash/test/run.sh          after ./run.sh -n -l yash, with the same CPU: linux, or wasm
#   sh candles/yash/test/run.sh /bin/sh  has them test wash instead, & only prints what fails
# differs.txt has the tests known to fail. On Linux yash fails none:
#   ppid        uses ps -o ppid= PID, which isn't POSIX
#   tilde       root's home is /, & ~root/ is / then, not //
set -e
cd "$(dirname "$0")/../../.."
. candles/yash/candle.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gzip -dc "out/src/${source##* }" | tar -xf - -C "$tmp"
t=$tmp/yash-$version/tests
CPU=${CPU:-linux} timeout 300 ./run.sh -q -l yash -r "$t" -- sh -c '
	# not in its box, as the tests are out here
	cp /candles/yash/root/bin/yash /tmp/yash
	# with & they would start with INT & QUIT ignored
	ls *-p.tst | while read -r t; do grep -q %REQUIRETTY% $t || echo $t; done |
		xargs -n 1 -P 8 sh -c "timeout 60 /tmp/yash ./run-test.sh $1 \$0 </dev/null 2>/dev/null || echo \$0: it did not get to its end" >ends
' sh "${1:-/tmp/yash}"
{ cat "$t/ends"; cat "$t"/*.trs | sed -n 's/^%%% ERROR\[[A-Z_]*\]: //p'; } | LC_ALL=C sort >"$tmp/fails"
echo "$(cat "$t"/*.trs | grep -c '^%%% OK') passed"
if [ $# -gt 0 ]; then cat "$tmp/fails"; exit; fi
diff candles/yash/test/differs.txt "$tmp/fails"
echo ok
