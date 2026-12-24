#!/bin/sh
# luwa builds itself: what it makes must be the same as what the lua layer's Lua made
#   sh boot/k1.sh sh layers/luwa/test/run.sh     from the top dir, after ./build.sh luwa
set -e
cd "$(dirname "$0")/../../.."
host=/bin/waxrun
out=$PWD/out/waxos/luwa
# waxos has no mktemp
tmp=${TMPDIR:-/tmp}/luwa.$$
mkdir "$tmp"
trap 'rm -rf "$tmp"' EXIT
cp -R "$out/tools" "$tmp/bin"
cp "$out/root/bin/luwa" "$tmp/bin/"
cp "$out/root/lib/luwa.wasm" /lib/
# with this PATH, sh is the one in WAXBIN
export WAXBIN="$tmp/bin" LUAC="luac '$tmp/comp.wasm'"
export LUWA_NOJIT=1
cd luwa
PATH=/bin "$host" luwa rt/mkcomp.lua "$tmp/comp.wasm"
cmp "$tmp/comp.wasm" "$out/tools/comp.wasm"
PATH=/bin "$host" luwa rt/mkrt.lua "$tmp/luwa.wasm"
cmp "$tmp/luwa.wasm" "$out/root/lib/luwa.wasm"
echo 'luwa builds itself: same bytes'
