# Builds wawk from hex.wasm & source, with no other compiler, assembler or awk.
#   sh boot/boot.sh WAXHOST OUT      from the top dir
# OUT/bin gets hex h1 w0 wa & wawk, & OUT/path an awk that runs it, to put in PATH.
# Each step is built by those before it. Skipped when nothing has changed since the last time
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
mkdir -p "$2"
out=$(cd "$2" && pwd)
d=boot
wawk=layers/wawk
sum=$(cat $d/* $wawk/make.awk $wawk/*/*.wa layers/base/*.wa "$host" | cksum)
[ -f "$out/sum" ] && [ "$(cat "$out/sum")" = "$sum" ] && exit 0
rm -rf "$out/sum" "$out/bin" "$out/first" "$out/path"
mkdir -p "$out/bin" "$out/path"
export LC_ALL=C WAXBIN="$out/bin"

cp $d/hex.wasm "$out/bin/hex"
"$host" hex <$d/hex.hex | cmp - $d/hex.wasm
"$host" hex <$d/h1.hex >"$out/bin/h1"
"$host" h1 <$d/w0.h1 >"$out/bin/w0"
"$host" w0 <$d/wa.w0 >"$out/bin/wa"

# the first wawk is wa's, & the next two are built by the one before. Those two must be the same
"$host" wa $wawk/user/wawk.wa >"$out/bin/wawk"
for n in 1 2; do
	"$host" wawk -f $wawk/make.awk $wawk/user/wawk.wa "$out/first"
	[ $n = 1 ] || cmp "$out/first" "$out/bin/wawk"
	cp "$out/first" "$out/bin/wawk"
done
rm -f "$out/first" "$out/first.d"

cat >"$out/path/awk" <<EOF
#!/bin/sh
WAXBIN='$out/bin' exec '$host' wawk "\$@"
EOF
chmod +x "$out/path/awk"
echo "$sum" >"$out/sum"
