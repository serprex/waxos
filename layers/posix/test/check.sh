#!/bin/sh
# Checks each wasm the posix layer built is valid, showing why not
cd "$(dirname "$0")/../../../target/waxos/posix/root/bin" || exit 1
for f in *; do
	head -c 4 "$f" | grep -q asm || continue
	wasm-tools validate --features all "$f" 2>&1 | grep -v "^$\|Caused\|failed to validate" | sed "s|^|$f: |" | head -2
done
