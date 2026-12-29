#!/bin/sh
# Builds candles, & runs their tests with wick test, in a waxwing that can reach this repo
#   ./candles/test.sh fetch ..     with CPU=linux, or CPU=wasm if that's set. CANDLES=DIR has more to test, see build.sh
set -e
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || { sed -n '2,3s/^# *//p' "$0" >&2; exit 2; }
export CPU=${CPU:-linux}
./run.sh -n
# their sources, as wick test builds them
./build.sh -s "$@"
exec ./run.sh -q -r . -- wick test -c out/recipes -s out/src -o out/candles "$@" </dev/null
