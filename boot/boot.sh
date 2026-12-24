# Builds wa, the assembler, & wawk from hex.wasm & source, with no other compiler, assembler or awk.
#   sh boot/boot.sh HOST OUT      from the top dir. HOST NAME ARGS.. runs $WAXBIN/NAME: host.js does, or bin/waxrun in waxos
# OUT/bin gets hex h1 w0 wa & wawk, & OUT/path a wa & an awk that run them, to put in PATH.
# Each step is built by those before it. Skipped when nothing has changed since the last time
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
mkdir -p "$2"
out=$(cd "$2" && pwd)
d=boot
wawk=layers/wawk
# before the sum, as the order of the files depends on it
export LC_ALL=C
sum=$(cat $d/boot.sh $d/hex.* $d/h1.hex $d/w0.h1 $d/wa.w0 $wawk/*/*.wa layers/base/*.wa "$host" | cksum)
[ -f "$out/sum" ] && [ "$(cat "$out/sum")" = "$sum" ] && exit 0
rm -rf "$out/sum" "$out/bin" "$out/path"
mkdir -p "$out/bin" "$out/path"
export WAXBIN="$out/bin"

cp $d/hex.wasm "$out/bin/hex"
"$host" hex <$d/hex.hex | cmp - $d/hex.wasm
"$host" hex <$d/h1.hex >"$out/bin/h1"
"$host" h1 <$d/w0.h1 >"$out/bin/w0"
"$host" w0 <$d/wa.w0 >"$out/bin/wa"
"$host" wa $wawk/user/wawk.wa "$out/bin/wawk"

run() {
	cat >"$out/path/$1" <<EOF
#!/bin/sh
WAXBIN='$out/bin' exec '$host' $2 "\$@"
EOF
	chmod +x "$out/path/$1"
}
run wa wa
run awk wawk
echo "$sum" >"$out/sum"
