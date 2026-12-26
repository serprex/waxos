# the XSI Development Utilities: SCCS, cflow & cxref
needs=posix-xsi
build() {
	d=$PWD/layers/posix-xsi-dev
	cp $d/lib/*.awk "$root/lib/"
	export C17ROOT="$root"
	for t in cflow cxref; do WAXBIN="$root/bin" "$host" c17 -o "$root/bin/$t" $d/$t/$t.c $d/cflow/scan.c & done
	wait
	for t in cflow cxref; do [ -x "$root/bin/$t" ] || exit 1; done
}
