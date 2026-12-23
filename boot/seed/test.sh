#!/bin/sh
# Boots the seed in QEMU & checks what's made there:
#   - hex h1 w0 k0 wa, each by the one before it, & wa again by itself, are the same bytes as on Linux
#   - ops.wa, run by k0, gives what waxhost does
#   sh boot/seed/test.sh WAXHOST OUT     from the top dir, OUT being boot.sh's
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
out=$(cd "$2" && pwd)
d=boot/seed
export LC_ALL=C WAXBIN="$out/bin"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
"$host" hex <$d/seed.hex >"$t/seed"
"$host" w0 <$d/k0.w0 >"$t/k0"
"$host" wa boot/wa.w0 "$t/wa"
"$host" wa $d/dump.w0 "$t/dump"
"$host" wa $d/ops.wa "$t/ops"

# tape TEXT ..: hex reads the first text, & what each writes reads the next. Last come the texts given, & a tar with the files.
# k0 has an empty text, see there
tape() {
	for f in boot/hex.hex boot/h1.hex boot/w0.h1 $d/k0.w0 /dev/null boot/wa.w0; do cat $f; printf '\0'; done
	printf '%s\0' "$@"
	tar --format=ustar -cf - boot
}
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
# boot NAME TEXT ..: what goes to the serial port ends up in $t/NAME.serial
boot() {
	n=$1
	shift
	tape "$@" >"$t/$n.tape"
	st=0
	timeout 60 qemu-system-x86_64 $accel -m 128M -no-reboot -display none -monitor none -serial "file:$t/$n.serial" \
		-device isa-debug-exit,iobase=0xf4,iosize=1 -kernel "$t/seed" -initrd "$t/$n.tape" || st=$?
	# QEMU exits with 1 when it's told 0
	[ $st = 1 ] || { echo "seed: QEMU gave $st"; tail -c 500 "$t/$n.serial" | cat -v; exit 1; }
}

# both at once
boot chain boot/wa.w0 $d/dump.w0 & chain=$!
boot ops $d/ops.wa & ops=$!
bad=0
wait $chain || bad=1
wait $ops || bad=1
[ $bad = 0 ] || exit 1

# dump writes each as its length, 4 bytes, low one first, then the file
for f in "$out/bin/hex" "$out/bin/h1" "$out/bin/w0" "$t/k0" "$out/bin/wa" "$t/wa" "$t/dump"; do
	n=$(($(wc -c <"$f")))
	printf "$(printf '\\%03o\\%03o\\%03o\\%03o' $((n & 255)) $((n >> 8 & 255)) $((n >> 16 & 255)) $((n >> 24)))"
	cat "$f"
done >"$t/want"
cmp "$t/want" "$t/chain.serial"
echo "ok seed: hex h1 w0 k0 wa, & wa by itself"

WAXBIN=$t "$host" ops 2>"$t/want" >/dev/null
cmp "$t/want" "$t/ops.serial"
echo "ok k0: ops.wa, $(($(wc -l <"$t/want"))) results"
