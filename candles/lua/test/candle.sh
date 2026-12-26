# Lua's own tests, then os.lua. _port skips what isn't the same on all systems: locales, loading C libraries & signals
build() {
	cd "../lua-$commit/testes"
	lua -e '_port=true' all.lua
	lua ../../test/os.lua
}
