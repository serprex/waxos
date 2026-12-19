# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin, $3 the dir with each layer's root
set -e
tools=$(cd "$3/posix-c-dev/root" && pwd)
# onelua.c includes all the others
C17ROOT=$tools WAXBIN=$tools/bin target/x86_64-unknown-linux-musl/release/waxhost \
	c17 -D LUA_USE_POSIX -o "$1/bin/lua$2" lua/onelua.c
cp lua/*.c lua/*.h "$1/src/lua/"
# Lua's own tests, & ours
mkdir -p "$1/test"
cp -r lua/testes "$1/test/lua"
cp layers/lua/test/os.lua "$1/test/lua/"
cp layers/lua/test/run.sh "$1/test/"
