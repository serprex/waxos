# c17, yacc, lex & ctags, with libc
needs=posix-sw-dev
# c17 is built with no C compiler: c.awk makes a first one, which makes the real one. That has to give itself again
build() {
	d=$PWD/layers/posix-c-dev
	t=$out/c17
	rm -rf "$t"
	mkdir -p "$t/bin" "$t/o" "$root/usr/lib" "$root/test"
	# archives keep the files' times, & each build should give the same bytes. This is 1980-01-01
	export C17ROOT="$root" LC_ALL=C SOURCE_DATE_EPOCH=315532800
	x() { WAXBIN="$t/bin" "$host" "$@"; }
	same() { cmp "$1" "$2" || { echo "posix-c-dev: $3" >&2; exit 1; }; }

	# the linker, for c17 & as a tool to make the first c17, & libc's .wa files
	mkdir "$t/wa"
	set -- $d/ld/ld.wa "$t/bin/ld" $d/c17/link.wa "$t/link.o"
	for f in $d/libc/*.wa; do n=${f##*/}; set -- "$@" "$f" "$t/wa/$n.o"; done
	while [ $# -gt 0 ]; do wa "$1" "$2"; shift 2; done & wa=$!

	# c makes yacc & lex, which make c17's parser & scanner. All three run at once
	# c OUT FILE.c ..   c.awk has no setjmp, for regex.c, or atomics & threads, for the others
	c() {
		o=$1
		shift
		for f in $d/libc/*.c; do case $f in */regex.c | */atomic.c | */thread.c | */pthread.c | */sem.c | */semopen.c | */timer.c) ;; *) set -- "$@" "$f" ;; esac; done
		awk -f $d/c17/c.awk $d/root/usr/include "$@" >"$o.wa"
		wa "$o.wa" "$o"
	}
	c "$t/bin/yacc" $d/yacc/yacc.c & y=$!
	c "$t/bin/lex" $d/lex/lex.c
	wait $y
	# c17's source, with what yacc & lex write. pp.c wants ../libc/hash.h
	mkdir "$t/libc"
	cp $d/libc/hash.h "$t/libc/"
	gen() {
		mkdir "$1"
		cp $d/c17/*.[chly] "$1"
		(cd "$1" && x yacc -d c.y && x lex c.l)
	}
	gen "$t/src"
	c "$t/c17a.o" "$t"/src/*.c
	wait $wa
	x ld "$t/c17a.o" "$t/link.o" "$t"/wa/*.o >"$t/bin/c17a"

	# libc
	(cd "$t/o" && x c17a -c $d/libc/*.c)
	mv "$t"/wa/*.o "$t/o/"
	# it has these too, but -l m & the like want a file
	for l in m rt xnet dl pthread; do printf '!<arch>\n' >"$root/usr/lib/lib$l.a"; done
	cp "$root/bin/ar" "$t/bin/ar"
	(cd "$t/o" && x ar -rc "$root/usr/lib/libc.a" *.o)

	(cd "$t/src" && x c17a -o "$t/bin/c17" *.c ../link.o && x c17 -o "$t/c17" *.c ../link.o)
	same "$t/c17" "$t/bin/c17" "c17 doesn't make itself again"
	cp "$t/bin/c17" "$root/bin/c17"
	x c17 -o "$root/bin/yacc" $d/yacc/yacc.c
	x c17 -o "$root/bin/lex" $d/lex/lex.c
	x c17 -o "$root/bin/ctags" $d/ctags/ctags.c
	# they write the same when c17 makes them
	cp "$root/bin/yacc" "$root/bin/lex" "$t/bin/"
	gen "$t/src2"
	for f in y.tab.c y.tab.h lex.yy.c; do same "$t/src/$f" "$t/src2/$f" "yacc or lex doesn't make $f again"; done
	for l in y l; do
		mkdir "$t/$l"
		(cd "$t/$l" && x c17 -c $d/lib$l/*.c && x ar -rc "$root/usr/lib/lib$l.a" *.o)
	done
	cp $d/test/*.sh "$root/test/"
	rm -r "$t"
}
