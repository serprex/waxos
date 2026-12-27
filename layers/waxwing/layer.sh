# It adds wick, which builds & installs candles: programs that aren't part of waxos, see candles/.
needs=posix-xsi
build() {
	# adds the screen & sound to libc. The times are as posix-c-dev has them
	t=$out/dev
	rm -rf "$t"
	mkdir "$t"
	export C17ROOT="$root" SOURCE_DATE_EPOCH=315532800
	d=$PWD/layers/waxwing
	(cd "$t" && WAXBIN="$root/bin" "$host" c17 -D _XOPEN_SOURCE=800 -c "$d"/libc/*.c && WAXBIN="$root/bin" "$host" ar -r "$root/usr/lib/libc.a" *.o)
	rm -r "$t"
	# for wick build
	cp -R "$recipes" "$root/src/candles"
}
