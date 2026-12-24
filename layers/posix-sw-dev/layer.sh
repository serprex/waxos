# ar, make, nm & strip, POSIX's Software Development option
needs=posix
build() {
	mkdir -p "$root/test"
	cp layers/posix-sw-dev/test/*.sh "$root/test/"
}
