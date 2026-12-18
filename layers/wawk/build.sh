# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin
set -e
LC_ALL=C awk -f wawk/rt/make.awk wawk/rt/main.wa "$1/lib/wawk.wasm"
rm -f "$1/lib/wawk.wasm.d"
mkdir -p "$1/src/wawk/rt"
cp wawk/rt/* "$1/src/wawk/rt/"
# awk is another name for the shim
cp "$1/bin/wawk$2" "$1/bin/awk$2"
