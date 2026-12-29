# X/Open System Interfaces: cal, compress, link, nl & the like, echo & who as XSI wants them, & C functions added to libc
needs='posix-upe posix-c-dev'
build() {
	d=$PWD/layers/posix-xsi
	# include/ has what goes in headers of posix-c-dev, before the #endif at their end
	for f in $(cd $d/include && find . -type f); do
		h=$root/usr/include/$f
		[ "$(tail -n 1 "$h")" = '#endif' ] || { echo "posix-xsi: $h doesn't end in #endif" >&2; exit 1; }
		{ sed \$d "$h"; cat "$d/include/$f"; echo '#endif'; } >"$out/edited"
		cat "$out/edited" >"$h"
	done
	sed -f $d/tabs.sed "$root/bin/tabs" >"$out/edited"
	! cmp -s "$out/edited" "$root/bin/tabs" || { echo "posix-xsi: tabs.sed changes nothing" >&2; exit 1; }
	cat "$out/edited" >"$root/bin/tabs"
	rm "$out/edited"
	t=$out/xsi
	rm -rf "$t"
	mkdir "$t"
	# a file with the name of one in libc takes its place: only random.c should, & conf.c, compiled again with what unistd.h has here.
	# The times are as posix-c-dev has them
	export C17ROOT="$root" SOURCE_DATE_EPOCH=315532800
	(cd "$t" && WAXBIN="$root/bin" "$host" c17 -D _XOPEN_SOURCE=800 -c $d/libc/*.c $d/../posix-c-dev/libc/conf.c && WAXBIN="$root/bin" "$host" ar -r "$root/usr/lib/libc.a" *.o)
	rm -r "$t"
	for u in ipcs ipcrm who; do WAXBIN="$root/bin" "$host" c17 -D _XOPEN_SOURCE=800 -o "$root/bin/$u" $d/$u/$u.c; done
}
