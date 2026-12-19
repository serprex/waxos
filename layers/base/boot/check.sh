# Checks what boot.sh made against wasm-tools & the host's awk, which must give the same bytes.
#   sh layers/base/boot/check.sh WAXHOST OUT     from the top dir, OUT being boot.sh's
host=$1 out=$2 bad=0
d=layers/base/boot
export LC_ALL=C WAXBIN="$out/bin" WAXLIB="$out/lib"
same() { if cmp "$2" "$3"; then echo "ok $1"; else echo "BAD $1"; bad=1; fi; }
for f in $d/*.wat layers/*/user/*.wat; do
	wasm-tools parse "$f" -o "$out/t1"
	wasm-tools strip -a "$out/t1" -o "$out/t2"
	"$host" wat <"$f" >"$out/t1"
	same "$f" "$out/t1" "$out/t2"
done
awk -f wawk/rt/make.awk wawk/rt/main.wa "$out/t1"
same wawk.wasm "$out/t1" "$out/lib/wawk.wasm"
awk -f wawk/rt/make.awk layers/wawk/user/wawk.wa "$out/t1"
same "the wawk shim" "$out/t1" "$out/bin/wawk"
for f in hex1 wat wa0; do wasm-tools validate "$out/bin/$f" || bad=1; done
rm -f "$out/t1" "$out/t1.d" "$out/t2"
exit $bad
