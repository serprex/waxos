# libarchive's programs: bsdtar, bsdcpio, bsdcat & bsdunzip
#   bsdtar -xf FILE       unpacks tar, zip, 7z, rar, cpio, iso, ar & more, by what's in it. What's packed with bzip2, xz or zstd can't be read yet
#   bsdtar -caf a.zip .   packs, as what the name ends with
#   bsdunzip a.zip        does what unzip does
version=3.8.12
source='https://github.com/libarchive/libarchive/releases/download/v3.8.12/libarchive-3.8.12.tar.gz 6f7a14d9988277aa115ef9b6c83a4aaae8e0ff0aa5861ed1e743dbd81f4d7454'
tools='posix-xsi zlib liblz4 libarchive'
wants=cwd
build() {
	cd libarchive-3.8.12
	for d in tar cpio cat unzip; do
		c17 -I /usr/include/libarchive -I libarchive -I libarchive_fe -I $d -D _XOPEN_SOURCE=800 -D HAVE_CONFIG_H \
			-o "$root/bin/bsd$d" $(ls $d/*.c | grep -v _windows) libarchive_fe/*.c -l archive -l z -l lz4
	done
}
