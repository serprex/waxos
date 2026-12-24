# It adds wick, which builds & installs candles: programs that aren't part of waxos, see candles/.
needs=posix-xsi
# wick build gets sources with it
candles=fetch
build() {
	mkdir -p "$root/test"
	cp layers/waxwing/test/*.sh "$root/test/"
	# for wick build
	cp -R candles "$root/src/"
}
