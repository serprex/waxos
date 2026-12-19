# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin, $3 the dir with each layer's root
set -e
host=$PWD/target/x86_64-unknown-linux-musl/release/waxhost
# what it's built with: the lua layer's tools, & luac to compile the prelude. test/run.sh uses it too
tools=$(cd "$1/.." && pwd)/tools
rm -rf "$tools"
mkdir "$tools"
cp "$3"/lua/root/bin/* "$tools/"
LC_ALL=C awk -f wawk/rt/make.awk layers/luwa/luac.wa "$tools/luac"
rm -f "$tools/luac.d"
(
	cd luwa
	# with this PATH, sh is the one in WAXBIN
	export PATH=/bin WAXBIN="$tools" LUAC="luac '$tools/comp.wasm'"
	"$host" lua rt/mkcomp.lua "$tools/comp.wasm"
	"$host" lua rt/mkrt.lua "$tools/luwa.wasm"
)
cp "$tools/luwa.wasm" "$1/lib/"
cp -r luwa/rt "$1/src/luwa/"
# the lua layer's /bin/lua stays when both are in
[ -e "$1/bin/lua$2" ] || cp "$1/bin/luwa$2" "$1/bin/lua$2"
