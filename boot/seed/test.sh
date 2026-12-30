#!/bin/sh
# Boots the seeds in QEMU, & x86's on Linux too, & checks what's made there:
#   - h0 h1 w0 k0 wa, each by the one before it, & wa again by itself, are the same bytes as in node
#   - ops.wa, run by k0, gives what node does
#   - with only the seed: h0 h1 w0, & k0 as w0 compiles it, are the same bytes as in node
#   - ops.w0, run by the seed itself, gives what node does
#   - on x86: what h0.sh & k0.sh make, by wa there, are the same bytes as those we have
#   ./boot/seed/test.sh [x86 linux arm64 riscv]     from the top dir
set -e
host=$PWD/boot/js/host.js out=$PWD/out/boot
./boot/boot.sh "$host" "$out"
seeds=${*:-x86 linux arm64 riscv}
d=boot/seed
export LC_ALL=C WAXBIN="$out/bin"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
$d/k0.sh "$host" "$out"
"$host" wa boot/wa.w0 "$t/wa"
"$host" wa $d/ops.wa "$t/ops"
"$host" w0 <$d/ops.w0 >"$t/ops32"

accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
# boot SEED NAME: runs $t/NAME.tape. What goes to the serial port ends up in $t/NAME.serial
boot() {
	st=0 ok=0
	set -- "$1" "$2" -m 128M -no-reboot -display none -monitor none -serial "file:$t/$2.serial" -kernel "$t/seed-$1" -initrd "$t/$2.tape"
	a=$1 n=$2
	shift 2
	case $a in
	# QEMU exits with 1 when it's told 0
	x86) ok=1; timeout 60 qemu-system-x86_64 $accel -device isa-debug-exit,iobase=0xf4,iosize=1 "$@" || st=$? ;;
	arm64) timeout 60 qemu-system-aarch64 -M virt -cpu cortex-a72 -semihosting "$@" || st=$? ;;
	linux) timeout 60 "$t/seed-linux" "$t/$n.tape" </dev/null >/dev/null 2>"$t/$n.serial" || st=$? ;;
	riscv) timeout 60 qemu-system-riscv64 -M virt -bios none "$@" || st=$? ;;
	esac
	[ $st = $ok ] || { echo "$a seed: $n: it ended with $st"; tail -c 500 "$t/$n.serial" | cat -v; exit 1; }
}
texts() {
	for f in "$@"; do cat "$f"; printf '\0'; done
}
# what dump writes: each as its length, 4 bytes, low one first, then the file
dumped() {
	for f in "$@"; do
		n=$(($(wc -c <"$f")))
		printf "$(printf '\\%03o\\%03o\\%03o\\%03o' $((n & 255)) $((n >> 8 & 255)) $((n >> 16 & 255)) $((n >> 24)))"
		cat "$f"
	done
}

# on Linux the seed & k0 are x86's
dir() { [ $1 = linux ] && echo $d/x86 || echo $d/$1; }
# k0text SEED: k0 & its part for this CPU
k0text() {
	cat $d/k0.w0 $(dir $1)/k0.w0
}
# quits SEED: puts the code that ends QEMU with 0 there in a source that has it for x86
quits() {
	case $1 in
	x86) cat; return ;;
	linux) quit='\\x31\\xdb\\x8d\\x43\\x01\\xcd\\x80\\x90' ;;	# xor ebx ebx, lea eax [ebx + 1], int 0x80, nop
	arm64) quit='\\x00\\x00\\x80\\xd2\\x40\\x00\\x1f\\xd6' ;;	# mov x0 0, br x2
	riscv) quit='\\x13\\x05\\x00\\x00\\x67\\x00\\x06\\x00' ;;	# li a0 0, jr a2
	esac
	sed "s/^data quit .*/data quit at=0x80 \"$quit\"/"
}

# What's here is run by k0.
# tape SEED TEXT ..: h0 reads the first text, & what each writes reads the next. Last come the texts given. files has to come after all texts.
# k0 has an empty text, see there
tape() {
	texts boot/h0.h0 boot/h1.h0 boot/w0.h1
	k0text $1
	printf '\0\0'
	texts boot/wa.w0
	shift
	printf '%s\0' "$@"
}
files() {
	tar --format=ustar -cf - boot -C "$t" src
}
chain() {
	"$host" wa "$t/src/dump-$1.w0" "$t/dump-$1"
	k0text $1 | "$host" w0 >"$t/k0-$1"
	{ tape $1 boot/wa.w0 src/dump-$1.w0; files; } >"$t/wa-$1.tape"
	boot $1 wa-$1
	dumped "$out/bin/h0" "$out/bin/h1" "$out/bin/w0" "$t/k0-$1" "$out/bin/wa" "$t/wa" "$t/dump-$1" >"$t/wa-$1.want"
	cmp "$t/wa-$1.want" "$t/wa-$1.serial"
	echo "ok $1 seed: h0 h1 w0 k0 wa, & wa by itself"
}
ops() {
	{ tape $1 src/ops-$1.wa; files; } >"$t/k0ops-$1.tape"
	boot $1 k0ops-$1
	WAXBIN=$t "$host" ops 2>"$t/k0ops-$1.want" >/dev/null
	cmp "$t/k0ops-$1.want" "$t/k0ops-$1.serial"
	echo "ok $1 k0: ops.wa, $(($(wc -l <"$t/k0ops-$1.want"))) results"
}
# itself CPU/FILE: wa makes the program that writes this, which reads h0.h0, or x86's seed.h0 for uefi.h0
itself() {
	n=itself-${1%/*}-${1##*/}
	hex=boot/h0.h0
	[ $1 != x86/uefi.h0 ] || hex=$d/x86/seed.h0
	{
		tape x86 $d/${1%.*}.wa
		texts $hex
		files
	} >"$t/$n.tape"
	boot x86 "$n"
	case $1 in
	*/seed.h0) "$host" h0 <"$t/$n.serial" | cmp - "$t/seed-${1%/*}" ;;
	*.h0) "$host" h0 <"$t/$n.serial" >"$t/$n.made"; "$host" h0 <$d/$1 | cmp - "$t/$n.made" ;;
	*) cmp "$t/$n.serial" $d/$1 ;;
	esac
	echo "ok ${1%.*}.wa, assembled in QEMU, gives $1"
}

# plain SEED: with nothing but the seed
plain() {
	# k0 with dump in place of its _start, so that w0 has much to do
	{
		k0text $1 | sed '/^export _start/d; s/^func _start$/func k0_start/'
		sed '1,/^export ram/d' "$t/src/dump-$1.w0"
	} >"$t/large-$1.w0"
	quits $1 <$d/ops.w0 >"$t/ops-$1.w0"
	"$host" w0 <"$t/large-$1.w0" >"$t/large-$1"
	# this one ends with its last page, & has no 0 there, so a seed that takes it as longer reads what isn't there
	{ texts boot/h0.h0 boot/h1.h0 boot/w0.h1; cat "$t/large-$1.w0"; } >"$t/chain-$1.tape"
	printf '%*s' $((4096 - $(wc -c <"$t/chain-$1.tape") % 4096)) '' >>"$t/chain-$1.tape"
	texts boot/h0.h0 boot/h1.h0 boot/w0.h1 "$t/ops-$1.w0" >"$t/ops-$1.tape"
	boot $1 chain-$1
	dumped "$out/bin/h0" "$out/bin/h1" "$out/bin/w0" "$t/large-$1" >"$t/chain-$1.want"
	cmp "$t/chain-$1.want" "$t/chain-$1.serial"
	boot $1 ops-$1
	WAXBIN=$t "$host" ops32 2>"$t/ops-$1.want" >/dev/null
	cmp "$t/ops-$1.want" "$t/ops-$1.serial"
	echo "ok $1 seed: h0 h1 w0 & a large module, & $(($(wc -c <"$t/ops-$1.want") / 4)) results of ops.w0"
}

mkdir "$t/src"
for a in x86 linux arm64 riscv; do
	quits $a <$d/dump.w0 >"$t/src/dump-$a.w0"
	quits $a <$d/ops.wa >"$t/src/ops-$a.wa"
done

# all at once
all=
for a in x86 linux arm64 riscv; do
	"$host" h0 <$(dir $a)/seed.h0 >"$t/seed-$a"
done
chmod +x "$t/seed-linux"
for a in $seeds; do
	plain $a & all="$all $!"
	chain $a & all="$all $!"
	ops $a & all="$all $!"
done
case " $seeds " in *" x86 "*)
	for a in x86 arm64 riscv; do itself $a/seed.h0 & all="$all $!"; itself $a/k0.w0 & all="$all $!"; done
	itself x86/uefi.h0 & all="$all $!"
esac
bad=0
for p in $all; do wait $p || bad=1; done
exit $bad
