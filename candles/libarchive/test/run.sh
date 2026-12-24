#!/bin/sh
# Packs files with the libarchive candle & unpacks them. If this computer has a bsdtar, each has to read what the other wrote
#   sh candles/libarchive/test/run.sh     after ./run.sh -n -l libarchive, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
# files from an iso are read-only, & so are dirs
trap 'chmod -R u+w "$tmp"; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/in/sub"
cp build.sh "$tmp/in/text"
cp out/waxos/libarchive/root/bin/wash "$tmp/in/sub/wasm"
: >"$tmp/in/empty"
all='zip 7z tar tar.gz tar.lz4 cpio iso'
if command -v bsdtar >/dev/null; then
	# not 7z, as its headers would be LZMA, which the candle cannot read
	for f in $all; do
		[ $f != 7z ] || continue
		bsdtar -C "$tmp/in" -caf "$tmp/host.$f" text sub empty
	done
fi
CPU=${CPU:-linux} ./run.sh -q -l libarchive -r "$tmp" -- sh -ec '
	same() { cmp in/text $1/text; cmp in/sub/wasm $1/sub/wasm; cmp in/empty $1/empty; }
	for f in '"$all"'; do
		bsdtar -C in -caf ours.$f text sub empty
		for by in ours host; do
			[ -f $by.$f ] || continue
			mkdir $by.$f.d
			bsdtar -C $by.$f.d -xf $by.$f
			same $by.$f.d
		done
	done
	bsdunzip -q -d unzip ours.zip
	same unzip
	bsdunzip -p ours.zip sub/wasm | cmp - in/sub/wasm
	bsdtar --options zip:encryption=zipcrypt --passphrase secret -C in -cf locked.zip --format zip text
	bsdunzip -P secret -p locked.zip text | cmp - in/text
	if bsdunzip -P wrong -p locked.zip text >/dev/null 2>&1; then echo "a wrong password works"; exit 1; fi
	bsdcat ours.tar.gz | cmp - ours.tar
	mkdir cpio
	(cd cpio && bsdcpio -id --quiet <../ours.cpio)
	same cpio
	# pax reads its ustar
	mkdir pax
	bsdtar -C in -cf ustar --format ustar text sub empty
	(cd pax && pax -r <../ustar)
	same pax
	head -c 1000 ours.zip >cut.zip
	if bsdtar -tf cut.zip >/dev/null 2>&1 && bsdtar -xOf cut.zip >/dev/null 2>&1; then echo "a cut zip works"; exit 1; fi
'
if [ -f "$tmp/host.zip" ]; then
	for f in $all; do
		mkdir "$tmp/back.$f"
		bsdtar -C "$tmp/back.$f" -xf "$tmp/ours.$f"
		diff -r "$tmp/in" "$tmp/back.$f"
	done
fi
echo ok
