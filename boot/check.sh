# Checks what boot.sh made, & runs wa's tests.
#   sh boot/check.sh WAXHOST OUT     from the top dir, OUT being boot.sh's
# Wants wasm-tools, which checks that all wasm is valid
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
out=$(cd "$2" && pwd) bad=0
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
# wa as built by itself has to run the same too
mkdir "$t/bin"
mv "$t/wa" "$t/bin/wa"
WAXBIN=$t/bin "$host" wa $d/wa.w0 "$t/wa"
same "wa by itself" "$t/wa" "$t/bin/wa"
sh $d/test/run.sh "$host" wa || bad=1
for f in $d/test/*.wa layers/*/user/*.wa; do
	"$host" wa "$f" "$t/x" && valid "$f" "$t/x" || bad=1
done
rm -r "$t"
exit $bad
