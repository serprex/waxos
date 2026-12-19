# Lua 5.5 in C, from the lua dir, which build() gets. Built by c17. sh is for os.execute & io.popen
needs='base wash'
tools=posix-c-dev
waxhost=1
init='lua -i'
build() {
	c=$roots/posix-c-dev/root
	# onelua.c includes all the others
	C17ROOT="$c" WAXBIN="$c/bin" "$host" \
		c17 -D LUA_USE_POSIX -o "$root/bin/lua" lua/onelua.c
	cp lua/*.c lua/*.h "$root/src/lua/"
	# Lua's own tests, & ours
	mkdir -p "$root/test"
	cp -r lua/testes "$root/test/lua"
	cp layers/lua/test/os.lua "$root/test/lua/"
	cp layers/lua/test/run.sh "$root/test/"
}
