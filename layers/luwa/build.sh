# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin
set -e
# luwa builds with host lua & node
ninja -C luwa >/dev/null
cp luwa/rt.wasm "$1/lib/luwa.wasm"
cp "$1/bin/luwa$2" "$1/bin/lua$2"
