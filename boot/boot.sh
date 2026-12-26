#!/bin/sh
# Builds wa, the assembler, & wawk from h0.wasm & source, with no other compiler, assembler or awk.
#   ./boot/boot.sh HOST OUT      from the top dir. HOST NAME ARGS.. runs $WAXBIN/NAME: host.js does, or bin/waxrun in waxos
# OUT/bin gets h0 h1 w0 wa & wawk, & OUT/path a wa & an awk that run them, to put in PATH.
# Each step is built by those before it. Skipped when nothing has changed since the last time
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
mkdir -p "$2"
out=$(cd "$2" && pwd)
d=boot
wawk=layers/wawk
# before sum, as order of files depends on it
export LC_ALL=C
sum=$(cat $d/boot.sh $d/h0.* $d/h1.h0 $d/w0.h1 $d/wa.w0 $wawk/*/*.wa layers/base/*.wa "$host" | cksum)
[ -f "$out/sum" ] && [ "$(cat "$out/sum")" = "$sum" ] && exit 0
rm -rf "$out/sum" "$out/bin" "$out/path"
mkdir -p "$out/bin" "$out/path"
export WAXBIN="$out/bin"

cp $d/h0.wasm "$out/bin/h0"
"$host" h0 <$d/h0.h0 | cmp - $d/h0.wasm
"$host" h0 <$d/h1.h0 >"$out/bin/h1"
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
