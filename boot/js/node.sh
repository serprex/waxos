#!/bin/sh
# As boot/k1.sh, but in node: runs a command in waxos, in the top dir, with the posix layer's tools. It has nothing from kernel/ or jit/,
# so it still builds when those don't
#   sh boot/js/node.sh CMD [ARG ..]
set -e
cd "$(dirname "$0")/../.."
top=$(pwd -P)
mkdir -p out
t=$(mktemp -d "$top/out/node.XXXXXX")
trap 'rm -rf "$t"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$t/root/bin" "$t/root/tmp" "$t/root/lib" "$t/root/etc/waxos"
export WAXBIN="$t/root/bin"
boot/js/host.js boot/hex.wasm <boot/h1.hex >"$WAXBIN/h1"
boot/js/host.js h1 <boot/w0.h1 >"$WAXBIN/w0"
boot/js/host.js w0 <boot/wa.w0 >"$WAXBIN/wa"
boot/js/host.js wa layers/wash/user/wash.wa "$WAXBIN/wash"
boot/js/host.js wa os/alone.wa "$t/os.wasm"
tar --format=ustar -cf "$t/root.tar" -C "$t/root" .
node js/node.js -r . "$t/root.tar" wash boot/start.sh "$@" </dev/null
