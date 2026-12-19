#!/bin/sh
# luwa builds itself: what it makes must be the same as what the lua layer's Lua made
#   layers/luwa/test/run.sh     on Linux, after ./run.sh -l luwa -n
set -e
cd "$(dirname "$0")/../../.."
host=$PWD/target/x86_64-unknown-linux-musl/release/waxhost
out=$PWD/target/waxos/luwa
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -r "$out/tools" "$tmp/bin"
cp "$out/root/bin/luwa" "$tmp/bin/"
# with this PATH, sh is the one in WAXBIN
export WAXBIN="$tmp/bin" WAXLIB="$out/root/lib" LUAC="luac '$tmp/comp.wasm'"
# the JIT makes this many times slower, as wasmtime compiles each module it makes
export LUWA_NOJIT=1
cd luwa
PATH=/bin "$host" luwa rt/mkcomp.lua "$tmp/comp.wasm"
cmp "$tmp/comp.wasm" "$out/tools/comp.wasm"
PATH=/bin "$host" luwa rt/mkrt.lua "$tmp/luwa.wasm"
cmp "$tmp/luwa.wasm" "$out/root/lib/luwa.wasm"
echo 'luwa builds itself: same bytes'
