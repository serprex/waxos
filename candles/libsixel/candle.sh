# libsixel, which makes pictures into sixels: text that xterm, foot & some other terminals show as a picture
#   img2sixel FILE.png       it knows JPEG, GIF, BMP & PNM too. waxos's own terminal in the page doesn't show sixels
# As a library it's used with c17 -l sixel -l png -l z -l m
version=1.8.7-r2
source='https://github.com/saitoha/libsixel/archive/refs/tags/v1.8.7-r2.tar.gz 1b083d1d4e53b0017ca3b63d43207ce70001dd229d856a72f4f953c6958a1f0e'
tools='posix-xsi zlib libpng'
wants=cwd
build() {
	cd libsixel-1.8.7-r2
	mkdir -p "$root/usr/include" "$root/usr/lib"
	sed 's/@PACKAGE_VERSION@/1.8.7/; s/@LS_LTVERSION@/1:6:0/; s/@attr_func_deprecated@//' include/sixel.h.in >include/sixel.h
	set -- -I ../include -I include -I src -D HAVE_CONFIG_H -D _XOPEN_SOURCE=800
	c17 -c "$@" $(ls src/*.c | grep -Ev '/(tests|malloc_stub)\.c$')
	ar -rc "$root/usr/lib/libsixel.a" *.o
	c17 "$@" -o "$root/bin/img2sixel" converters/img2sixel.c "$root/usr/lib/libsixel.a" -l png -l z -l m
	cp include/sixel.h "$root/usr/include/"
}
