# builds the layers & candles inside waxos: cd /src/waxos && sh build.sh LAYER ..
needs=posix
build() {
	s=$root/src/waxos
	mkdir -p "$s/out/src"
	cp -R boot layers build.sh "$s/"
	cp -R "$recipes" "$s/candles"
	# there's no network in QEMU, so only candles whose sources were got before can be built there
	for c in "$recipes"/*/candle.sh; do
		c=${c%/*}
		get "${c##*/}" source | while read -r url sum; do
			[ ! -f "out/src/$sum" ] || cp "out/src/$sum" "$s/out/src/"
		done
	done
}
