# libarchive, a library that reads & writes archives. It has no programs, bsdtar has those: name it, zlib & liblz4 in tools, & build with
# c17 -l archive -l z -l lz4. What's packed with bzip2, xz or zstd can't be read yet
version=3.8.12
source='https://github.com/libarchive/libarchive/releases/download/v3.8.12/libarchive-3.8.12.tar.gz 6f7a14d9988277aa115ef9b6c83a4aaae8e0ff0aa5861ed1e743dbd81f4d7454'
tools='posix-xsi zlib liblz4'
build() {
	mkdir -p "$root/usr/include/libarchive" "$root/usr/lib"
	# bsdtar is built with the same settings
	cp include/config.h "$root/usr/include/libarchive/"
	cd libarchive-3.8.12
	# all but the files for other systems
	c17 -c -I ../include -I libarchive -D _XOPEN_SOURCE=800 -D HAVE_CONFIG_H $(ls libarchive/*.c | grep -Ev '_windows|_bhfi|_disk_acl_')
	ar -rc "$root/usr/lib/libarchive.a" *.o
	cp libarchive/archive.h libarchive/archive_entry.h "$root/usr/include/"
}
