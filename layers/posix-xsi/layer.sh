# X/Open System Interfaces: cal, compress, link, nl & the like, echo & who as XSI wants them, & C functions added to libc
needs='posix-upe posix-c-dev'
build() {
	d=$PWD/layers/posix-xsi
	t=$out/xsi
	rm -rf "$t"
	mkdir "$t"
	# a file with the name of one in libc takes its place: only random.c should. The times are as posix-c-dev has them
	export C17ROOT="$root" SOURCE_DATE_EPOCH=315532800
	(cd "$t" && WAXBIN="$root/bin" "$host" c17 -D _XOPEN_SOURCE=800 -c $d/libc/*.c && WAXBIN="$root/bin" "$host" ar -r "$root/usr/lib/libc.a" *.o)
	rm -r "$t"
	for u in ipcs ipcrm who; do WAXBIN="$root/bin" "$host" c17 -D _XOPEN_SOURCE=800 -o "$root/bin/$u" $d/$u/$u.c; done
	mkdir -p "$root/test"
	cp $d/test/*.sh "$root/test/"
}
