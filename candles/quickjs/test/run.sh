#!/bin/sh
# QuickJS's own tests with the quickjs candle, a few at a time in 4 waxos, & what they leave out
#   sh candles/quickjs/test/run.sh     after ./run.sh -n -l quickjs, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
export CPU=${CPU:-linux} CPUS=2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src=$(sed -n 's/^source=.* \([0-9a-f]*\).$/\1/p' candles/quickjs/candle.sh)
mkdir "$tmp/src"
tar -xzf "out/src/$src" -C "$tmp/src"
for i in 0 1 2 3; do
	mkdir "$tmp/$i"
	cp -r "$tmp"/src/*/tests "$tmp/$i/"
	cp candles/quickjs/test/some.sh "$tmp/$i/"
	timeout 100 ./run.sh -q -l quickjs -r "$tmp/$i" -- sh some.sh $i </dev/null >"$tmp/$i.out" 2>&1 || echo "part $i ended with $?" >>"$tmp/$i.out" &
done
mkdir "$tmp/own"
cp candles/quickjs/test/own.mjs "$tmp/own/"
./run.sh -q -l quickjs -r "$tmp/own" -- sh -ec '
	timeout 20 qjs own.mjs a "b c"
	printf "[1,2n].map(String)\n.quit\n" | timeout 20 qjs -i | grep -q "1.*2"
' </dev/null >"$tmp/own.out" 2>&1 || echo "own.mjs ended with $?" >>"$tmp/own.out" &
wait
cat "$tmp"/*.out
[ -z "$(cat "$tmp"/*.out)" ] || exit 1
echo ok
