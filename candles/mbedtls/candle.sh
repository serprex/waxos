# mbedTLS, a library for TLS 1.2 & 1.3, certificates & crypto. It has no programs: name it in tools, & build with c17 -l mbedtls
version=3.6.8
source='https://github.com/Mbed-TLS/mbedtls/archive/refs/tags/mbedtls-3.6.8.tar.gz 245c192db137c25224b02f72c06f77144d1f2f29823648a022e20fc159b45260'
tools=posix-xsi
build() {
	cd mbedtls-mbedtls-3.6.8
	mkdir -p "$root/usr/include" "$root/usr/lib"
	# in the header itself, so what's built with the library has the same settings
	cat ../waxos.h >>include/mbedtls/mbedtls_config.h
	c17 -c -D _XOPEN_SOURCE=800 -D __unix__ -I include -I library library/*.c ../getentropy.c
	ar -rc "$root/usr/lib/libmbedtls.a" *.o
	cp -R include/mbedtls include/psa "$root/usr/include/"
}
