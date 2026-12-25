# curl's library, for http & https. It has no programs, curl has that: name it, mbedtls & zlib in tools, & build with
# c17 -l curl -l mbedtls -l z. It looks for certificates to trust in /etc/ssl/cert.pem, which curl's candle has
version=8.24.0
source='https://curl.se/download/curl-8.24.0.tar.gz 879678355aba249bff88332d297dae28c606dbd435720faa52d166c2abf15ef4'
tools='posix-xsi zlib mbedtls'
build() {
	mkdir -p "$root/usr/include/curl" "$root/usr/lib"
	# curl is built with the same settings
	cp include/curl_config.h "$root/usr/include/curl/"
	cd curl-8.24.0
	c17 -c -I ../include -I include -I lib -D _XOPEN_SOURCE=800 -D HAVE_CONFIG_H -D CURL_STATICLIB -D BUILDING_LIBCURL lib/*.c lib/*/*.c
	ar -rc "$root/usr/lib/libcurl.a" *.o
	cp include/curl/*.h "$root/usr/include/curl/"
}
