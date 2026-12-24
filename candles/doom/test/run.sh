#!/bin/sh
# Doom plays a demo, which has to end where it always does, & then a level, which has to be seen & heard
#   sh candles/doom/test/run.sh     after ./run.sh -n -l doom, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export CPU=${CPU:-linux}
bad() { echo "doom: $*"; exit 1; }
# how many colors there are
colors() { tail -c +16 "$1" | od -An -v -t x1 -w3 | sort -u | wc -l; }
# it ends with a message, as an error
./run.sh -q -l doom -g "$tmp/demo.ppm" -a "$tmp/demo.wav" -- doom -timedemo demo1 </dev/null >"$tmp/out" 2>&1 || :
grep -q '^timed 7117 gametics' "$tmp/out" || { cat "$tmp/out"; bad "the demo went another way"; }
[ "$(colors "$tmp/demo.ppm")" -gt 50 ] || bad "no picture of the demo"
./run.sh -q -l doom -g "$tmp/level.ppm" -a "$tmp/level.wav" -- timeout 4 doom -warp 1 1 </dev/null >"$tmp/out" 2>&1 || :
[ "$(head -c 15 "$tmp/level.ppm" | tr '\n' ' ')" = "P6 320 200 255 " ] || { cat "$tmp/out"; bad "no picture"; }
[ "$(colors "$tmp/level.ppm")" -gt 50 ] || bad "a picture of nothing"
# music is heard most of the time
tail -c +45 "$tmp/level.wav" | od -An -v -t d2 -w4 | awk '$1 > 200 || $1 < -200 { n++ } END { exit !(n > 24000) }' || bad "no music"
echo ok
