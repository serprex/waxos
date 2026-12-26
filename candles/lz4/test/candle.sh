# lz4 packs files & unpacks them, & reads host.lz4, which lz4 made on Linux
tools="$tools posix" source=
build() {
	cp candle.sh text
	cp /bin/lz4 wasm
	: >empty
	cat text wasm >both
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
	awk "BEGIN { while (n++ < 2000) print n }" >want
	lz4 -dc host.lz4 | cmp - want
}
