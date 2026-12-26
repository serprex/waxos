# curl, which sends & gets over http & https
#   curl https://example.com           prints it
#   curl -LO https://example.com/FILE  keeps it in the current dir, from where it moved to if it did
# Certificates are checked against Mozilla's list, in /etc/ssl/cert.pem in its box. --cacert FILE has others, & -k checks none
version=8.24.0
source='https://curl.se/download/curl-8.24.0.tar.gz 879678355aba249bff88332d297dae28c606dbd435720faa52d166c2abf15ef4
https://curl.se/ca/cacert-2026-12-03.pem e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12'
tools='posix-xsi zlib mbedtls libcurl'
wants='cwd net /etc/resolv.conf'
build() {
	mkdir -p "$root/etc/ssl"
	cp cacert-2026-12-03.pem "$root/etc/ssl/cert.pem"
	cd curl-8.24.0
	# curlinfo.c is a program of its own
	c17 -I /usr/include/curl -I include -I lib -I src -D _XOPEN_SOURCE=800 -D HAVE_CONFIG_H -D CURL_STATICLIB \
		-o "$root/bin/curl" $(ls src/*.c | grep -v curlinfo) src/toolx/*.c -l curl -l mbedtls -l z
}
