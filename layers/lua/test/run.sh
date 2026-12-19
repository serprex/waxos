#!/bin/sh
# Runs Lua's own tests, then os.lua
#   layers/lua/test/run.sh     on Linux, after ./run.sh -l lua -n
#   sh /test/run.sh            in waxos: ./run.sh -l lua -- sh /test/run.sh
# _port skips what isn't the same on all systems: locales, loading C libraries & signals
set -e
# only waxos has this dir. The layer has no [ to ask with
if cd /test/lua 2>/dev/null; then
	os=os.lua
	x() { "$@"; }
else
	top=$(cd "$(dirname "$0")/../../.." && pwd)
	export WAXBIN=$top/target/waxos/lua/root/bin
	x() { PATH=/bin "$top/target/x86_64-unknown-linux-musl/release/waxhost" "$@"; }
	os=../os.lua
	# they write files
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	cp -r "$top/lua/testes" "$top/layers/lua/test/os.lua" "$tmp"
	cd "$tmp/testes"
fi
x lua -e '_port=true' all.lua
x lua "$os"
