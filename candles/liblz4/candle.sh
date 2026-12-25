# LZ4's library. It has no programs: name it in tools, & build with c17 -l lz4
version=1.11.1
source='https://github.com/lz4/lz4/releases/download/v1.11.1/lz4-1.11.1.tar.gz 683fed08a844ad012196381e40badf80c0bbe4962959761416d41c9e67d77ec7'
tools=posix-xsi
build() {
	mkdir -p "$root/usr/include" "$root/usr/lib"
	cd lz4-1.11.1/lib
	c17 -c -D XXH_NAMESPACE=LZ4_ *.c
	ar -rc "$root/usr/lib/liblz4.a" *.o
	cp lz4.h lz4hc.h lz4frame.h lz4file.h "$root/usr/include/"
}
