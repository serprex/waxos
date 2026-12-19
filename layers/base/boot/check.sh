# Checks what boot.sh made against make.awk run by the host's awk, which must give the same bytes.
#   sh layers/base/boot/check.sh WAXHOST OUT     from the top dir, OUT being boot.sh's
# wasm-tools takes out make.awk's name section, & checks the steps' wasm is valid
host=$1 out=$2 bad=0
d=layers/base/boot
export LC_ALL=C WAXBIN="$out/bin" WAXLIB="$out/lib"
same() { if cmp "$2" "$3"; then echo "ok $1"; else echo "BAD $1"; bad=1; fi; }
# make.awk reads .w0 too, but wants names in .wa
cp $d/test.w0 "$out/test.wa"
cp $d/wa.w0 "$out/wa.wa"
awk -f wawk/rt/make.awk "$out/test.wa" "$out/t1" "$out/wa.wa" "$out/t2" wawk/rt/main.wa "$out/t3" layers/wawk/user/wawk.wa "$out/t4"
wasm-tools strip -a "$out/t1" -o "$out/t5"
"$host" w0 <$d/test.w0 >"$out/t6"
wasm-tools validate "$out/t6" || bad=1
same test.w0 "$out/t6" "$out/t5"
wasm-tools strip -a "$out/t2" -o "$out/t5"
same wa "$out/bin/wa" "$out/t5"
"$host" wa $d/wa.w0 >"$out/t6"
same "wa from itself" "$out/t6" "$out/bin/wa"
same wawk.wasm "$out/t3" "$out/lib/wawk.wasm"
same "the wawk shim" "$out/t4" "$out/bin/wawk"
# every layer's tools, by wa & by make.awk
mkdir -p "$out/t"
set --
for f in layers/*/user/*.wa; do set -- "$@" "$f" "$out/t/$(echo "$f" | tr / _).x"; done
awk -f wawk/rt/make.awk "$@"
while [ $# -gt 0 ]; do
	wasm-tools strip -a "$2" -o "$out/t5"
	"$host" wa "$1" >"$out/t6"
	same "$1" "$out/t6" "$out/t5"
	shift 2
done
rm -r "$out/t"
for f in h1 w0 wa; do wasm-tools validate "$out/bin/$f" || bad=1; done
rm -f "$out/test.wa" "$out/wa.wa" "$out"/t[1-6] "$out"/t[1-4].d
exit $bad
