# SQLite's shell, sqlite3. sh is for its .shell & .system
version=3.51.2
source='https://www.sqlite.org/2026/sqlite-autoconf-3510200.tar.gz fbd89f866b1403bb66a143065440089dd76100f2238314d92274a082d4f2b7bb'
needs='base wash'
tools='posix-xsi zlib'
wants=cwd
run=sqlite3
build() {
	cd sqlite-autoconf-3510200
	# zlib is for .archive, zipfile(), & sqlar. There are no threads, & a program can't map a file others see change
	c17 -I ../include -I . -D _XOPEN_SOURCE=800 -D SQLITE_THREADSAFE=0 -D SQLITE_OMIT_LOAD_EXTENSION -D SQLITE_OMIT_WAL \
		-D SQLITE_MAX_MMAP_SIZE=0 -D SQLITE_HAVE_ZLIB -o "$root/bin/sqlite3" shell.c sqlite3.c -l z
}
