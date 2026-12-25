# libjpeg, the Independent JPEG Group's library that reads & writes JPEG pictures. It has no programs: name it in tools, & build with c17 -l jpeg
version=10
source='https://www.ijg.org/files/jpegsrc.v10.tar.gz 8b9eaa13242690ebd03e1728ab1edf97a81a78ed6e83624d493655f31ac95ab5'
tools=posix-xsi
build() {
	cd jpeg-10
	mkdir -p "$root/usr/include" "$root/usr/lib"
	cp jconfig.txt jconfig.h
	# jmemnobs.c keeps all in memory, with no temporary files
	c17 -c $(ls j*.c | grep -Ev '^jmem(ansi|dos|mac|name)\.c$|^jpegtran\.c$')
	ar -rc "$root/usr/lib/libjpeg.a" *.o
	cp jconfig.h jmorecfg.h jpeglib.h jerror.h "$root/usr/include/"
}
