# libarchive's bsdtar, bsdcpio, bsdcat & bsdunzip, & its library, for c17 -l archive -l z -l lz4 with zlib & lz4 in tools too
#   bsdtar -xf FILE       unpacks tar, zip, 7z, rar, cpio, iso, ar & more, by what's in it. What's packed with bzip2, xz or zstd can't be read yet
#   bsdtar -caf a.zip .   packs, as what the name ends with
#   bsdunzip a.zip        does what unzip does
version=3.8.12
source='https://github.com/libarchive/libarchive/releases/download/v3.8.12/libarchive-3.8.12.tar.gz 6f7a14d9988277aa115ef9b6c83a4aaae8e0ff0aa5861ed1e743dbd81f4d7454'
tools='posix-xsi zlib lz4'
wants=cwd
build() {
	mkdir -p "$root/usr/include" "$root/usr/lib"
	cd libarchive-3.8.12
	c() { c17 -I ../include -I libarchive -I libarchive_fe -D _XOPEN_SOURCE=800 -D HAVE_CONFIG_H "$@"; }
	# all but the files for other systems
	c -c $(ls libarchive/*.c | grep -Ev '_windows|_bhfi|_disk_acl_')
	ar -rc "$root/usr/lib/libarchive.a" *.o
	cp libarchive/archive.h libarchive/archive_entry.h "$root/usr/include/"
	for d in tar cpio cat unzip; do
		c -I $d -o "$root/bin/bsd$d" $(ls $d/*.c | grep -v _windows) libarchive_fe/*.c "$root/usr/lib/libarchive.a" -l z -l lz4
	done
}
