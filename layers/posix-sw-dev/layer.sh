# ar, make, nm & strip, POSIX's Software Development option
needs=posix
init='sh -i'
build() {
	mkdir -p "$root/test"
	cp layers/posix-sw-dev/test/*.sh "$root/test/"
}
