# Builds wawk from hex.wasm & source, with no other compiler, assembler or awk.
#   sh layers/base/boot/boot.sh WAXHOST OUT      from the top dir
# OUT/bin gets hex h1 w0 wa & wawk, OUT/lib wawk.wasm, & OUT/path an awk that runs it, to put in PATH.
# Each step is built by those before it. Skipped when nothing has changed since the last time
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
mkdir -p "$2"
out=$(cd "$2" && pwd)
d=layers/base/boot
shim=layers/wawk/user/wawk.wa
sum=$(cat $d/* wawk/rt/* layers/base/wasi.wa $shim "$host" | cksum)
[ -f "$out/sum" ] && [ "$(cat "$out/sum")" = "$sum" ] && exit 0
rm -rf "$out/sum" "$out/bin" "$out/lib" "$out/first" "$out/path"
mkdir -p "$out/bin" "$out/lib" "$out/first" "$out/path"
export LC_ALL=C WAXBIN="$out/bin" WAXLIB="$out/lib"

cp $d/hex.wasm "$out/bin/hex"
"$host" hex <$d/hex.hex | cmp - $d/hex.wasm
"$host" hex <$d/h1.hex >"$out/bin/h1"
"$host" h1 <$d/w0.h1 >"$out/bin/w0"
"$host" w0 <$d/wa.w0 >"$out/bin/wa"

# the first wawk is wa's, & the next two are built by the one before. Those two must be the same
"$host" wa wawk/rt/main.wa >"$out/lib/wawk.wasm"
"$host" wa $shim >"$out/bin/wawk"
for n in 1 2; do
	"$host" wawk -f wawk/rt/make.awk wawk/rt/main.wa "$out/first/wawk.wasm" $shim "$out/first/wawk"
	[ $n = 1 ] || { cmp "$out/first/wawk.wasm" "$out/lib/wawk.wasm"; cmp "$out/first/wawk" "$out/bin/wawk"; }
	cp "$out/first/wawk.wasm" "$out/lib/wawk.wasm"
	cp "$out/first/wawk" "$out/bin/wawk"
done
rm -r "$out/first"

cat >"$out/path/awk" <<EOF
#!/bin/sh
WAXBIN='$out/bin' WAXLIB='$out/lib' exec '$host' wawk "\$@"
EOF
chmod +x "$out/path/awk"
echo "$sum" >"$out/sum"
