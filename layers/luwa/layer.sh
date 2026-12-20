# Lua: /lib/luwa.wasm from the luwa submodule, & the shim that runs it as luwa & lua. Built by the lua layer's Lua
needs=base
tools=lua
waxhost=1
init=luwa
build() {
	# what it's built with: the lua layer's tools, & luac to compile the prelude. test/run.sh uses it too
	t=$out/tools
	rm -rf "$t"
	mkdir "$t"
	cp "$roots"/lua/root/bin/* "$t/"
	LC_ALL=C awk -f layers/wawk/make.awk layers/luwa/luac.wa "$t/luac"
	rm -f "$t/luac.d"
	(
		cd luwa
		# with this PATH, sh is the one in WAXBIN
		export PATH=/bin WAXBIN="$t" LUAC="luac '$t/comp.wasm'"
		"$host" lua rt/mkcomp.lua "$t/comp.wasm"
		"$host" lua rt/mkrt.lua "$t/luwa.wasm"
	)
	cp "$t/luwa.wasm" "$root/lib/"
	cp -r luwa/rt "$root/src/luwa/"
	# the lua layer's /bin/lua stays when both are in
	[ -e "$root/bin/lua" ] || cp "$root/bin/luwa" "$root/bin/lua"
}
