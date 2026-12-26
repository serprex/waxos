# bsdtar packs files & unpacks them, & reads host.*, which bsdtar made on Linux
tools="$tools posix-xsi" source=
build() {
	mkdir -p in/sub
	cp candle.sh in/text
	cp /bin/bsdtar in/sub/wasm
	: >in/empty
	same() { cmp in/text $1/text; cmp in/sub/wasm $1/sub/wasm; cmp in/empty $1/empty; }
	for f in zip 7z tar tar.gz tar.lz4 cpio iso; do
		bsdtar -C in -caf ours.$f text sub empty
		mkdir ours.$f.d
		bsdtar -C ours.$f.d -xf ours.$f
		same ours.$f.d
	done
	awk "BEGIN { while (n++ < 2000) print n }" >want
	for f in host.*; do bsdtar -xOf $f text | cmp - want; done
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
}
