# LZ4's lz4, unlz4 & lz4cat
version=1.11.1
source='https://github.com/lz4/lz4/releases/download/v1.11.1/lz4-1.11.1.tar.gz 683fed08a844ad012196381e40badf80c0bbe4962959761416d41c9e67d77ec7'
needs=wash
tools='posix-xsi liblz4'
wants=cwd
build() {
	cd lz4-1.11.1/programs
	c17 -I ../lib -D XXH_NAMESPACE=LZ4_ -D _XOPEN_SOURCE=800 -D __unix__ -o "$root/bin/lz4" *.c -l lz4
	# elsewhere these are links, & lz4 goes by the name it's called with
	printf '#!/bin/sh\nexec lz4 -d "$@"\n' >"$root/bin/unlz4"
	printf '#!/bin/sh\nexec lz4 -dcfmq "$@"\n' >"$root/bin/lz4cat"
}
