#!/bin/sh
# Builds candles, & runs their tests with wick test, in a waxwing that can reach this repo
#   sh candles/test.sh lua ..     with CPU=linux, or CPU=wasm if that's set
set -e
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || { sed -n '2,3s/^# *//p' "$0" >&2; exit 2; }
export CPU=${CPU:-linux}
./run.sh -n
# also gets their sources
./build.sh "$@"
exec ./run.sh -q -r . -- wick test -c candles -s out/src -o out/candles "$@" </dev/null
