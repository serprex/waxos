#!/bin/sh
# Tests virtio.wa in QEMU: see virtio.wa here. Nothing leaves this computer
#   sh kernel/tests/virtio.sh [x86 arm64 riscv]     from the top dir
set -e
sh boot/boot.sh "$PWD/boot/js/host.js" "$PWD/out/boot"
. boot/tape.sh
export LC_ALL=C
sh kernel/ops/hex.sh "$PWD/boot/js/host.js" "$PWD/out/boot"
sh boot/seed/k0.sh "$PWD/boot/js/host.js" "$PWD/out/boot"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
# try CPU NAME TEXT FLAG ..
try() {
	a=$1 n=$1-$2 text=$3
	shift 3
	{
		texts_of $a $a | sed "s,src/waxos/kernel/$a/main.wa,kernel/tests/virtio-$a.wa,"
		printf '%s\0' "$text"
		tar --format=ustar -cf - kernel jit boot/wa.w0
	} >"$t/$n.tape"
	set -- -m 256M -no-reboot -display none -monitor none -serial "file:$t/$n" -kernel "$t/seed-$a" -initrd "$t/$n.tape" "$@"
	st=0 good=0
	case $a in
	# QEMU exits with 1 when it's told 0
	x86) good=1; timeout 60 qemu-system-x86_64 $accel -device isa-debug-exit,iobase=0xf4,iosize=1 "$@" || st=$? ;;
	arm64) timeout 300 qemu-system-aarch64 -M virt -cpu cortex-a72 -semihosting "$@" || st=$? ;;
	riscv) timeout 300 qemu-system-riscv64 -M virt -bios none "$@" || st=$? ;;
	esac
	if [ $st = $good ] && [ "$(cat "$t/$n")" = ok ]; then echo "ok virtio $n"
	else echo "virtio $n: it ended with $st"; tail -c 500 "$t/$n"; return 1; fi
}
all=
for a in ${*:-x86 arm64 riscv}; do
	seed_of $a >"$t/seed-$a"
	try $a none none -nic none & all="$all $!"
	if [ $a = x86 ]; then
		try $a net net -netdev user,id=n -device virtio-net-pci,netdev=n & all="$all $!"
		try $a new net -netdev user,id=n -device virtio-net-pci-non-transitional,netdev=n & all="$all $!"
		try $a cores net -smp 4 -m 2G -netdev user,id=n -device virtio-net-pci,netdev=n & all="$all $!"
	else
		new="-global virtio-mmio.force-legacy=false"
		try $a net net $new -netdev user,id=n -device virtio-net-device,netdev=n & all="$all $!"
		# with others next to it, & more memory
		try $a more net $new -m 2G -device virtio-rng-device -netdev user,id=n -device virtio-net-device,netdev=n -device virtio-rng-device & all="$all $!"
		# QEMU's default is the old way, which we don't have
		try $a old none -netdev user,id=n -device virtio-net-device,netdev=n & all="$all $!"
		if [ $a = arm64 ]; then try $a cores net $new -smp 4 -netdev user,id=n -device virtio-net-device,netdev=n & all="$all $!"; fi
	fi
done
st=0
for p in $all; do wait $p || st=1; done
exit $st
