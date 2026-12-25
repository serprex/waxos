# libpng, a library that reads & writes PNG pictures. It has no programs: name it & zlib in tools, & build with c17 -l png -l z -l m
version=1.6.59
source='https://github.com/pnggroup/libpng/archive/refs/tags/v1.6.59.tar.gz 2540302a1844ad2b2b501977abecfa850f265f97b78f065a712ab4074a89f5b5'
tools='posix-xsi zlib'
build() {
	cd libpng-1.6.59
	mkdir -p "$root/usr/include" "$root/usr/lib"
	cp scripts/pnglibconf.h.prebuilt pnglibconf.h
	c17 -c -D _POSIX_C_SOURCE=202405 $(ls png*.c | grep -v pngtest)
	ar -rc "$root/usr/lib/libpng.a" *.o
	cp png.h pngconf.h pnglibconf.h "$root/usr/include/"
}
