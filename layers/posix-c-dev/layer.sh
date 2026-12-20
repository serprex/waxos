# c17, yacc, lex & ar, with a C library
needs=posix
waxhost=1
init='sh -i'
# c17 is built with no C compiler: c.awk makes a first one, which makes the real one. That has to give itself again
build() {
	d=$PWD/layers/posix-c-dev b=$PWD/boot
	t=$out/c17
	rm -rf "$t"
	mkdir -p "$t/bin" "$t/o" "$root/usr/lib" "$root/test"
	export C17ROOT="$root" LC_ALL=C
	x() { WAXBIN="$t/bin" "$host" "$@"; }
	same() { cmp "$1" "$2" || { echo "posix-c-dev: $3" >&2; exit 1; }; }

	# w0, from what's in git
	cp $b/hex.wasm "$t/bin/hex"
	x hex <$b/h1.hex >"$t/bin/h1"
	x h1 <$b/w0.h1 >"$t/bin/w0"

	# the linker, for c17 & as a tool to make the first c17, & libc's .wa files
	mkdir "$t/wa"
	set -- $d/ld/ld.wa "$t/bin/ld" $d/c17/link.wa "$t/link.o"
	for f in $d/libc/*.wa; do n=${f##*/}; set -- "$@" "$f" "$t/wa/$n.o"; done
	awk -f layers/wawk/make.awk "$@" & wa=$!

	# c makes yacc & lex, which make c17's parser & scanner. All three run at once, as does w0 on what they give
	# c.awk has no setjmp, for regex.c
	c() {
		for f in $d/libc/*.c; do case $f in */regex.c) ;; *) set -- "$@" "$f" ;; esac; done
		awk -f $d/c17/c.awk $d/root/usr/include "$@" | x w0
	}
	c $d/yacc/yacc.c >"$t/bin/yacc" & y=$!
	c $d/lex/lex.c >"$t/bin/lex"
	wait $y
	# c17's source, with what yacc & lex write
	gen() {
		mkdir "$1"
		cp $d/c17/*.[chly] "$1"
		(cd "$1" && x yacc -d c.y && x lex c.l)
	}
	gen "$t/src"
	c "$t"/src/*.c >"$t/c17a.o"
	wait $wa
	x ld "$t/c17a.o" "$t/link.o" "$t"/wa/*.o >"$t/bin/c17a"

	# libc. ar needs it to be made, & it needs ar
	(cd "$t/o" && x c17a -c $d/libc/*.c)
	rm "$t"/wa/*.d
	mv "$t"/wa/*.o "$t/o/"
	for l in c m rt xnet dl; do printf '!<arch>\n' >"$root/usr/lib/lib$l.a"; done
	x c17a -o "$t/bin/ar" $d/ar/ar.c "$t"/o/*.o
	rm "$root/usr/lib/libc.a"
	# the archive keeps their times, & each build should give the same bytes
	TZ=UTC0 touch -t 198001010000 "$t"/o/*.o
	(cd "$t/o" && x ar -rc "$root/usr/lib/libc.a" *.o)

	(cd "$t/src" && x c17a -o "$t/bin/c17" *.c ../link.o && x c17 -o "$t/c17" *.c ../link.o)
	same "$t/c17" "$t/bin/c17" "c17 doesn't make itself again"
	cp "$t/bin/c17" "$root/bin/c17"
	x c17 -o "$root/bin/ar" $d/ar/ar.c
	x c17 -o "$root/bin/yacc" $d/yacc/yacc.c
	x c17 -o "$root/bin/lex" $d/lex/lex.c
	# they write the same when c17 makes them
	cp "$root/bin/yacc" "$root/bin/lex" "$t/bin/"
	gen "$t/src2"
	for f in y.tab.c y.tab.h lex.yy.c; do same "$t/src/$f" "$t/src2/$f" "yacc or lex doesn't make $f again"; done
	for l in y l; do
		mkdir "$t/$l"
		(cd "$t/$l" && x c17 -c $d/lib$l/*.c && TZ=UTC0 touch -t 198001010000 *.o && x ar -rc "$root/usr/lib/lib$l.a" *.o)
	done
	cp $d/test/*.sh "$root/test/"
	rm -r "$t"
}
