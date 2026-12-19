# Builds wawk from hex0.wasm & source, with no other compiler, assembler or awk.
#   sh layers/base/boot/boot.sh WAXHOST OUT      from the top dir
# OUT/bin gets hex0 hex1 wat wa0 & wawk, OUT/lib wawk.wasm, & OUT/path an awk that runs it, to put in PATH.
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

cp $d/hex0.wasm "$out/bin/hex0"
"$host" hex0 <$d/hex0.hex | cmp - $d/hex0.wasm
"$host" hex0 <$d/hex1.hex >"$out/bin/hex1"
"$host" hex1 <$d/wat.h1 >"$out/bin/wat"
"$host" wat <$d/wa0.wat >"$out/bin/wa0"

# wa0 reads a file & all it includes from stdin, see there
wa0() {
	{
		cat "$1"
		sed -n 's/^include "\(.*\)"$/\1/p' "$1" | while read -r f; do
			printf '\f%s\n' "$f"
			cat "${1%/*}/$f"
		done
	} | "$host" wa0
}
# the first wawk is wa0's, & the next two are built by the one before. Those two must be the same
wa0 wawk/rt/main.wa >"$out/lib/wawk.wasm"
wa0 $shim >"$out/bin/wawk"
for n in 1 2; do
	"$host" wawk -f wawk/rt/make.awk wawk/rt/main.wa "$out/first/wawk.wasm"
	"$host" wawk -f wawk/rt/make.awk $shim "$out/first/wawk"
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
