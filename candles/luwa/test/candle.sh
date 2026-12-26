# luwa builds itself: the runtime it makes must be the same as the one Lua made
tools="$tools base posix"
build() {
	wa ../luac.wa /tmp/luac
	chmod +x /tmp/luac
	cd "../luwa-$commit"
	export LUAC='/tmp/luac /tmp/comp.wasm' LUWA_NOJIT=1
	luwa rt/mkcomp.lua /tmp/comp.wasm
	luwa rt/mkrt.lua /tmp/luwa.wasm
	cmp /tmp/luwa.wasm /lib/luwa.wasm
}
