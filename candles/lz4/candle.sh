# LZ4's lz4, unlz4 & lz4cat, & its library, for c17 -l lz4
version=1.11.1
source='https://github.com/lz4/lz4/releases/download/v1.11.1/lz4-1.11.1.tar.gz 683fed08a844ad012196381e40badf80c0bbe4962959761416d41c9e67d77ec7'
needs=wash
tools=posix-xsi
wants=cwd
build() {
	mkdir -p "$root/usr/include" "$root/usr/lib"
	cd lz4-1.11.1/lib
	c17 -c -D XXH_NAMESPACE=LZ4_ *.c
	ar -rc "$root/usr/lib/liblz4.a" *.o
	cp lz4.h lz4hc.h lz4frame.h lz4file.h "$root/usr/include/"
	cd ../programs
	c17 -I ../lib -D XXH_NAMESPACE=LZ4_ -D _XOPEN_SOURCE=800 -D __unix__ -o "$root/bin/lz4" *.c ../lib/*.o
	# elsewhere these are links, & lz4 goes by the name it's called with
	printf '#!/bin/sh\nexec lz4 -d "$@"\n' >"$root/bin/unlz4"
	printf '#!/bin/sh\nexec lz4 -dcfmq "$@"\n' >"$root/bin/lz4cat"
}
