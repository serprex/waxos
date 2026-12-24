# darkhttpd, a web server for the files in a dir. Its run serves the dir it's started in, at port 8080. More flags can follow
#   ./run.sh -l darkhttpd -- darkhttpd . --port 80
version=1.17
source='https://github.com/emikulic/darkhttpd/archive/refs/tags/v1.17.tar.gz 4fee9927e2d8bb0a302f0dd62f9ff1e075748fa9f5162c9481a7a58b41462b56'
tools=posix-xsi
wants='cwd net'
run='darkhttpd . --port 8080'
build() {
	# there's no syslog yet, so it doesn't know --syslog
	sed -e '/printf("\\t--syslog/,/);/d' -e 's/strcmp(argv\[i\], "--syslog") == 0/0/' darkhttpd-1.17/darkhttpd.c >darkhttpd.c
	c17 -I include -D _XOPEN_SOURCE=800 -o "$root/bin/darkhttpd" darkhttpd.c
}
