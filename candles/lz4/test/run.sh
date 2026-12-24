#!/bin/sh
# Packs files with the lz4 candle & unpacks them. If this computer has an lz4, each has to read what the other wrote
#   sh candles/lz4/test/run.sh     after ./run.sh -n -l lz4, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp build.sh "$tmp/text"
cp out/waxos/lz4/root/bin/wash "$tmp/wasm"
: >"$tmp/empty"
cat "$tmp/text" "$tmp/wasm" >"$tmp/both"
if command -v lz4 >/dev/null; then lz4 -q "$tmp/text" "$tmp/host.lz4"; fi
CPU=${CPU:-linux} ./run.sh -q -l lz4 -r "$tmp" -- sh -ec '
	for f in text wasm empty; do
		for l in 1 9 12; do
			lz4 -q -$l $f $f.$l.lz4
			unlz4 -q $f.$l.lz4 out.$f.$l
			cmp $f out.$f.$l
		done
	done
	lz4cat text.1.lz4 empty.9.lz4 wasm.12.lz4 | cmp - both
	lz4 <both | lz4 -d | cmp - both
	if lz4 -t text 2>/dev/null; then echo "lz4 -t: text is not packed"; exit 1; fi
	[ ! -f host.lz4 ] || lz4 -dc host.lz4 | cmp - text
'
if [ -f "$tmp/host.lz4" ]; then
	for f in text wasm empty; do
		for l in 1 9 12; do lz4 -dcq "$tmp/$f.$l.lz4" | cmp - "$tmp/$f"; done
	done
fi
echo ok
