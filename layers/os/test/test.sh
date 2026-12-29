#!/bin/sh
# Tests os by itself: ip.wa in node, & test.wa in node, then in QEMU, where the seed & k0 build & run it.
# The layers' tests, in node, test the rest of it, see readme.md
#   ./layers/os/test/test.sh     from the top dir
set -e
host=$PWD/boot/js/host.js out=$PWD/out/boot
./boot/boot.sh "$host" "$out"
export LC_ALL=C WAXBIN="$out/bin"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"

"$host" wa layers/os/init.wa "$t/init.wasm"
"$host" wa layers/os/test/test.wa "$t/os-test"
if command -v wasm-tools >/dev/null; then wasm-tools validate --features all "$t/init.wasm"; fi
# it goes to 2
[ "$(WAXBIN=$t "$host" os-test 2>&1 >/dev/null)" = ok ] || { WAXBIN=$t "$host" os-test >/dev/null; exit 1; }
echo "ok os"
"$host" wa layers/os/test/ip.wa "$t/ip-test"
[ "$(WAXBIN=$t "$host" ip-test 2>&1 >/dev/null)" = ok ] || { WAXBIN=$t "$host" ip-test >/dev/null; exit 1; }
echo "ok ip & tcp"

./boot/seed/k0.sh "$host" "$out"
"$host" h0 <boot/seed/x86/seed.h0 >"$t/seed"
{
	for f in boot/h0.h0 boot/h1.h0 boot/w0.h1; do cat $f; printf '\0'; done
	cat boot/seed/k0.w0 boot/seed/x86/k0.w0; printf '\0\0'
	cat boot/wa.w0; printf '\0'
	printf 'layers/os/test/test.wa\0'
	tar --format=ustar -cf - layers/os/*.wa layers/os/test/test.wa kernel/heap.wa boot/wa.w0
} >"$t/tape"
st=0
timeout 60 qemu-system-x86_64 $accel -m 256M -no-reboot -display none -monitor none -serial "file:$t/serial" \
	-device isa-debug-exit,iobase=0xf4,iosize=1 -kernel "$t/seed" -initrd "$t/tape" || st=$?
# QEMU exits with 1 when it's told 0
[ "$st $(cat "$t/serial")" = "1 ok" ] || { echo "os: QEMU gave $st"; tail -c 500 "$t/serial" | cat -v; exit 1; }
echo "ok os in k0"
