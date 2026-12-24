#!/bin/sh
# Runs Lua's own tests, then os.lua, with the lua candle on Linux. CPU=wasm does it in node
#   sh candles/lua/test/run.sh     after ./run.sh -n -l lua, with the same CPU
# _port skips what isn't the same on all systems: locales, loading C libraries & signals
set -e
cd "$(dirname "$0")/../../.."
. candles/lua/candle.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gzip -dc "out/src/${source##* }" | tar -xf - -C "$tmp"
t=$tmp/lua-$commit/testes
cp candles/lua/test/os.lua "$t/"
CPU=${CPU:-linux} ./run.sh -q -l lua -r "$t" -- sh -ec "lua -e '_port=true' all.lua; lua os.lua"
