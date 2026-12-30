#!/bin/sh
# Tests starting from UEFI, in QEMU with OVMF, see ovmf in boot/host.sh: with 1 core & more, more RAM than there is under 4 GiB, no tape, & a screen & keyboard with
# no serial port
#   ./kernel/test/uefi.sh     from the top dir. It builds the posix layer
set -e
. boot/tape.sh
./run.sh -u -n -l posix
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
firm=$(ovmf)
# ends NAME STATUS CMD ..: how waxos ended with CMD
ends() {
	n=$1 want=$2 st=0
	shift 2
	timeout 60 ./run.sh -q -u -l posix -- "$@" >"$t/$n" 2>&1 </dev/null || st=$?
	[ $st = $want ] || { echo "uefi $n: it ended with $st, not $want"; tail -c 500 "$t/$n"; return 1; }
	echo "ok uefi $n"
}
# boots DIR FLAG ..: QEMU's status for a disk with what's in DIR
boots() {
	d=$1 st=0
	shift
	accel="-accel kvm -cpu host"
	[ -w /dev/kvm ] || accel="-cpu max"
	timeout 60 qemu-system-x86_64 $accel -m 2G -no-reboot -display none -nic none -bios "$firm" -drive "if=none,id=boot,format=raw,snapshot=on,file=fat:$d" \
		-device ide-hd,drive=boot,bootindex=0 -device isa-debug-exit,iobase=0xf4,iosize=1 "$@" || st=$?
	return $st
}
none() {
	mkdir -p "$t/disk/EFI/BOOT"
	from_hex boot/seed/x86/uefi.h0 >"$t/disk/EFI/BOOT/BOOTX64.EFI"
	st=0
	boots "$t/disk" -vga none -monitor none -serial stdio </dev/null >"$t/none" 2>&1 || st=$?
	[ $st = 3 ] && grep -q "no file named tape" "$t/none" || { echo "uefi none: it ended with $st"; tail -c 500 "$t/none"; return 1; }
	echo "ok uefi none"
}
# types a command that needs shift & ctrl
typed() {
	st=0
	{
		sleep 8
		for k in f a l s e ctrl-c e x i t spc shift-4 shift-9 shift-9 4 shift-equal 1 shift-0 shift-0 ret; do
			echo "sendkey $k"
			sleep 0.2
		done
		sleep 5
	} | boots "$PWD/out/waxos/posix/uefi" -vga std -serial none -monitor stdio >"$t/typed" 2>&1 || st=$?
	[ $st = 11 ] || { echo "uefi typed: it ended with $st"; return 1; }
	echo "ok uefi typed"
}
all=
CPUS=1 ends one 3 sh -c 'exit 3' & all="$all $!"
CPUS=4 ends four 3 sh -c 'exit 3' & all="$all $!"
QEMUFLAGS='-m 6G' ends large 0 ls / & all="$all $!"
none & all="$all $!"
typed & all="$all $!"
bad=0
for p in $all; do wait $p || bad=1; done
exit $bad
