#!/bin/sh
# Makes arm.bin & riscv.bin again, after a change to their .s. Wants llvm
set -e
cd "$(dirname "$0")"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
asm() {
	n=$1
	shift
	llvm-mc "$@" -filetype=obj -o "$t/o" "$n.s"
	# nothing may be left for a linker
	! llvm-readelf -r "$t/o" | grep R_ || exit 1
	llvm-objcopy -O binary -j .text "$t/o" "$n.bin"
}
asm arm -triple=aarch64
asm riscv -triple=riscv64 -mattr=+m,+f,+d,+zicsr,+zifencei,-c,-relax
