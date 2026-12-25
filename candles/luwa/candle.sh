version=5.5.1
commit=d96a5f4e9c5c25423b247727682e4986a9e8478e798ae743e6b5547c80b5c813
source="https://github.com/serprex/luwa/archive/$commit.tar.gz dd4e522d5a82dc4a7b7193ad4e22bad06700a4d0c3eb98c2e3923f6f9f7d542c"
needs='base wash'
tools='base posix lua'
wants=cwd
run=luwa
build() {
	mkdir "$root/lib"
	wa luwa.wa "$root/bin/luwa"
	# compiles the prelude, with the compiler mkcomp.lua makes
	wa luac.wa /tmp/luac
	chmod +x /tmp/luac
	export LUAC='/tmp/luac /tmp/comp.wasm'
	cd "luwa-$commit"
	lua rt/mkcomp.lua /tmp/comp.wasm
	lua rt/mkrt.lua "$root/lib/luwa.wasm"
}
