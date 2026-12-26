# Links, a web browser. Escape has its menu, g goes to a URL, / finds text, z goes back, & q quits
#   links http://example.com       in the terminal. links FILE.html shows a file in the current dir
#   links -g http://example.com    on the screen, with pictures & the mouse. -mode 1024x768 has more room than its 800x600
#   links -dump http://example.com     prints a page as text
# Certificates are checked against Mozilla's list, in /etc/ssl/cert.pem in its box. A page whose certificate is bad isn't shown: Links asks first
version=2.30
source='https://links.twibright.com/download/links-2.30.tar.gz 7f0d54f4f7d1f094c25c9cbd657f98bc998311122563b1d757c9aeb1d3423b9e
https://curl.se/ca/cacert-2026-12-03.pem e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12'
tools='waxwing zlib libpng libjpeg mbedtls'
wants='cwd net screen keep /etc/resolv.conf'
run=links
build() {
	cd links-2.30
	# a terminal has UTF-8 when nothing says otherwise
	sed '/^int get_default_charset/,/^}/s/i = 0;$/i = get_cp_index(cast_uchar "UTF-8");/' language.c >l.c
	mv l.c language.c
	# its own list of certificates is older
	sed '/define HAVE_BUILTIN_SSL_CERTIFICATES/d' links.h >l.h
	mv l.h links.h
	# all but the files for other systems. waxos.c has the screen, & ssl.c https
	set -- $(ls *.c | grep -Ev '^(dos|vms|hpux|framebuf)\.c$')
	c17 -I ../include -I . -D _XOPEN_SOURCE=800 -D HAVE_CONFIG_H -o "$root/bin/links" ../waxos.c ../ssl.c "$@" -l png -l jpeg -l mbedtls -l z -l m
	mkdir -p "$root/etc/ssl"
	cp ../cacert-2026-12-03.pem "$root/etc/ssl/cert.pem"
	echo 'root:x:0:0:root:/:/bin/sh' >"$root/etc/passwd"
}
