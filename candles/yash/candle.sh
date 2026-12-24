# yash, a shell that follows POSIX closely, & has arrays, [[ & more besides. As sh, or with -o posixly-correct, it's only the POSIX one
version=2.62
source='https://github.com/magicant/yash/releases/download/2.62/yash-2.62.tar.gz 4ee4871dd041fe73e269351d68c1fccecfc892d99ef125473c30335f6df0d3ee'
needs=posix
tools=posix-xsi
wants=cwd
run=yash
build() {
	cd yash-2.62
	c() { c17 -I ../include -I . "$@"; }
	c -o makesignum makesignum.c
	./makesignum >signum.h
	c -o "$root/bin/yash" $(ls *.c | grep -v makesignum) builtins/printf.c builtins/test.c
}
