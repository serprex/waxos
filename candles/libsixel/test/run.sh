#!/bin/sh
# img2sixel makes a picture of 2 by 2 pixels, & one of its own, into sixels
#   sh candles/libsixel/test/run.sh     after ./run.sh -n -l libsixel, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src=$(sed -n 's/^source=.* \([0-9a-f]*\).$/\1/p' candles/libsixel/candle.sh)
tar -xzf "out/src/$src" -C "$tmp" --strip-components=1
echo 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVQI12P4z8DA8J+BkYHh////DAAe9gT9SMYJHwAAAABJRU5ErkJggg==' | base64 -d >"$tmp/a.png"
CPU=${CPU:-linux} ./run.sh -q -l libsixel -r "$tmp" -- sh -ec '
	img2sixel a.png >a.six
	for f in snake.png snake.jpg snake.gif; do img2sixel images/$f >$f.six; done
' </dev/null
# 2 rows are the 2 low bits of a sixel: its left column has red above blue
esc=$(printf '\033')
grep -aq "${esc}P.*q\"1;1;2;2" "$tmp/a.six" || { cat -v "$tmp/a.six"; exit 1; }
for f in snake.png snake.jpg snake.gif; do [ "$(wc -c <"$tmp/$f.six")" -gt 100000 ]; done
echo ok
