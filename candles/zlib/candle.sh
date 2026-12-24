# zlib, a library that packs & unpacks gzip, zlib & raw deflate. It has no programs: name it in tools, & build with c17 -l z
version=1.4
source='https://github.com/madler/zlib/releases/download/v1.4/zlib-1.4.tar.gz 02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584'
tools=posix-xsi
build() {
	cd zlib-1.4
	mkdir -p "$root/usr/include" "$root/usr/lib"
	# what its configure does when there's a unistd.h
	sed '/^#if HAVE_UNISTD_H-0/s/HAVE_UNISTD_H-0/1/' zconf.h.in >zconf.h
	c17 -c -D _POSIX_C_SOURCE=202405 *.c
	ar -rc "$root/usr/lib/libz.a" *.o
	cp zlib.h zconf.h "$root/usr/include/"
}
