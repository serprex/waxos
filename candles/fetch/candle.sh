# fetch, which gets a file over https when its SHA-256 is known. TLS 1.3 is from picotls, with its own crypto, in C
version=1
commit=599baf2fed416f9d2acad15eb99b5489c96492ce
source="https://github.com/h2o/picotls/archive/$commit.tar.gz 9123b3d6e0a058f96c9f7fd9aa19a2429429c4246ddc44843cc8dd1c6472eec4"
tools=posix-xsi
wants='net /etc/resolv.conf'
build() {
	cd "picotls-$commit"
	set --
	for f in aes blockwise chacha20 chash curve25519 drbg gcm gf128 hmac modes poly1305 sha256; do set -- "$@" "deps/cifra/src/$f.c"; done
	for f in aes128 chacha20 random x25519; do set -- "$@" "lib/cifra/$f.c"; done
	# there are no threads. __builtin_ctzl is only for OCB, which isn't used
	c17 -D _XOPEN_SOURCE=800 -D '__attribute__(x)=' -D __thread= -D '__builtin_ctzl(x)=0' -D PTLS_HAVE_LOG=0 \
		-I ../include -I include -I deps/cifra/src -I deps/cifra/src/ext -o "$root/bin/fetch" ../fetch.c lib/picotls.c lib/hpke.c "$@"
}
