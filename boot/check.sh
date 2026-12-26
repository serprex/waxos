#!/bin/sh
# Checks what boot.sh made, & runs wa's tests.
#   ./boot/check.sh     from the top dir
# Wants wasm-tools, which checks that all wasm is valid
host=$PWD/boot/js/host.js out=$PWD/out/boot
./boot/boot.sh "$host" "$out"
bad=0
d=boot
export LC_ALL=C WAXBIN="$out/bin"
same() { if cmp "$2" "$3"; then echo "ok $1"; else echo "BAD $1"; bad=1; fi; }
valid() { if wasm-tools validate --features all "$2"; then echo "ok $1"; else echo "BAD $1"; bad=1; fi; }
t=$out/check
rm -rf "$t"
mkdir "$t"
for f in h1 w0 wa wawk; do valid $f "$out/bin/$f"; done
# w0 & wa have to give the same bytes for .w0, less the names, which only wa writes
for f in test wa; do
	"$host" w0 <$d/$f.w0 >"$t/w0"
	"$host" wa $d/$f.w0 "$t/wa"
	wasm-tools strip -a "$t/wa" -o "$t/strip"
	valid $f.w0 "$t/w0"
	same "$f.w0 by wa" "$t/w0" "$t/strip"
done
# the wa that can add marks, by both too
{ echo 'const COVER 1'; cat $d/wa.w0; } | "$host" w0 >"$t/w0"
"$host" wa cover/wa.wa "$t/cover"
wasm-tools strip -a "$t/cover" -o "$t/strip"
valid cover/wa.wa "$t/w0"
same "cover/wa.wa by wa" "$t/w0" "$t/strip"
# wa as built by itself has to run the same too
mkdir "$t/bin"
mv "$t/wa" "$t/bin/wa"
WAXBIN=$t/bin "$host" wa $d/wa.w0 "$t/wa"
same "wa by itself" "$t/wa" "$t/bin/wa"
$d/test/run.sh "$host" wa || bad=1
for f in $d/test/*.wa layers/*/user/*.wa candles/*/*.wa; do
	"$host" wa "$f" "$t/x" && valid "$f" "$t/x" || bad=1
done
rm -r "$t"
exit $bad
