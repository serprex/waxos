#!/bin/sh
# Builds waxos & boots it in QEMU, with the serial console on this terminal.
#   ./run.sh                       Waxwing, the distro, & its sh
#   ./run.sh -l LAYER              pick a layer, or a candle. build.sh builds them, & says what's in one
#   ./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status, or 127 if that's more
#   CPU=linux ./run.sh -r DIR      with this computer's own DIR in it, at its own path, where commands start. What they change there
#                                  changes for real. -r DIR:AT has it at AT instead, as long as there's nothing there yet, & commands start
#                                  where they do without it. There can be more than one -r, & the last DIR is where they start
#   ./run.sh -p -- awk -f x.awk    say why programs' code stopped & how often, at the end. With CPU=linux also what took the time,
#                                  see kernel/linux/prof.sh
#   ./run.sh -n                    only build: the root is in out/waxos/LAYER/root, & what QEMU boots next to it
#   ./run.sh -q ..                 quick: builds nothing, & uses what the last ./run.sh -n for that layer & CPU left
#   ./run.sh -w                    only build the web page, with js/build.sh
#   ./run.sh -w -l posix -l lua    a web page with a menu of layers. The first is the default, & names the dir
# ^C goes to waxos. ^A x stops QEMU
#   CPU=arm64 ./run.sh ..         or riscv, emulated by QEMU. x86 if not set
#   CPU=linux ./run.sh ..         without QEMU: the x86 seed runs as a program, with all else the same. ^C goes to waxos there too
#   CPU=wasm ./run.sh ..          in node, where k1 is wasm & so is what it compiles programs to. -r works there too
# CPU=linux & wasm have this computer's network. What listens on 0.0.0.0 in waxos can be reached from outside.
# x86, arm64 & riscv have the one QEMU makes, where 10.0.2.2 is this computer
#   HOSTFWD=,hostfwd=tcp::8080-:80 ./run.sh ..   what listens on port 80 there can be reached at 8080 here
#   CPUS=1 ./run.sh ..             how many cores, all of this computer's if not set. arm64 has 8 at most, & riscv & wasm 1 so far
#   QEMUFLAGS=.. ./run.sh ..       more flags for QEMU, as -monitor or -s
set -e
from=$PWD
cd "$(dirname "$0")"
. boot/tape.sh
cpu=${CPU:-x86}
seedcpu=$cpu
case $cpu in
x86) seed=seed tape=tape ;;
arm64 | riscv) seed=seed-$cpu tape=tape-$cpu ;;
linux) seed=seed tape=tape-linux seedcpu=x86 ;;
wasm) tape=tape-wasm seedcpu=js ;;
*) echo "run.sh: CPU is x86, linux, arm64, riscv or wasm" >&2; exit 2 ;;
esac
layers=
build_only=
quick=
web=
profile=
reals=
start=
while getopts l:npqr:w o; do
	case $o in
	r)
		case $cpu in linux | wasm) ;; *) echo "run.sh: -r is only for CPU=linux & wasm" >&2; exit 2 ;; esac
		case $OPTARG in *:/*) at=${OPTARG##*:} dir=${OPTARG%:*} ;; *) at= dir=$OPTARG ;; esac
		dir=$(cd "$from" && cd -- "$dir" && pwd -P)
		[ -n "$at" ] || at=$dir start=$dir
		reals="${reals}real $(word "$dir") $(word "$at")
" ;;
	l) case " $layers " in *" $OPTARG "*) ;; *) layers="$layers $OPTARG" ;; esac ;;
	n) build_only=1 ;;
	p) profile=1 ;;
	q) quick=1 ;;
	w) web=1 ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))
layers=${layers:-waxwing}
[ -z "$web" ] || exec sh js/build.sh $layers
layer=${layers# }
case $layer in *" "*) echo "run.sh: only -w takes more than one layer" >&2; exit 2 ;; esac

out=$PWD/out/waxos/$layer
if [ -z "$quick" ]; then
	./build.sh "$layer"
	if [ $cpu != wasm ]; then
		# by a new name first, as one that runs can't be written to
		seed_of $seedcpu >"$out/$seed.new"
		chmod +x "$out/$seed.new"
		mv "$out/$seed.new" "$out/$seed"
	fi
	files_of "$layer"
fi
# tape [ARG ..]: what the seed reads. ARG .. is the command
tape() {
	texts_of $cpu $seedcpu
	printf %s "$reals"
	[ -z "$profile" ] || echo profile
	[ -z "$start" ] || echo "cd $(word "$start")"
	if [ $# -gt 0 ]; then
		echo terminal
		quoted "$@"
	fi
	printf '\0'
	cat "$out/files.tar"
}
r=$reals s=$start p=$profile reals= start= profile=
[ -n "$quick" ] || tape >"$out/$tape"
[ -z "$build_only" ] || exit 0

tape=$out/$tape
if [ $# -gt 0 ] || [ -n "$r$p" ]; then
	reals=$r start=$s profile=$p
	# others can run at the same time
	tape=$(mktemp)
	trap 'rm -f "$tape"' EXIT
	tape "$@" >"$tape"
fi
st=0
if [ $cpu = wasm ]; then
	boot/seed/js/node.js "$tape" || st=$?
	exit $st
fi
if [ $cpu = linux ]; then
	if [ -n "$p" ]; then sh boot/boot.sh boot/js/host.js out/boot; sh kernel/linux/prof.sh boot/js/host.js out/boot "$out/$seed" "$tape" || st=$?
	else "$out/$seed" "$tape" || st=$?; fi
	exit $st
fi
set -- $QEMUFLAGS -m 2G -no-reboot -display none -serial mon:stdio -netdev "user,id=net$HOSTFWD" -kernel "$out/$seed" -initrd "$tape"
# the virt machines have the card without PCI, & by default as it was before virtio 1.0
mmio="-global virtio-mmio.force-legacy=false -device virtio-net-device,netdev=net"
case $cpu in
x86)
	accel="-accel kvm -cpu host"
	[ -w /dev/kvm ] || accel="-cpu max"
	# with -nic the card has no interrupts
	qemu-system-x86_64 $accel -device virtio-net-pci,netdev=net,romfile= -smp "${CPUS:-$(nproc)}" -device isa-debug-exit,iobase=0xf4,iosize=1 "$@" || st=$?
	# isa-debug-exit makes QEMU exit with (status << 1) | 1
	[ $((st & 1)) = 1 ] && st=$((st >> 1)) ;;
arm64)
	n=${CPUS:-$(nproc)}
	[ "$n" -le 8 ] || n=8
	qemu-system-aarch64 -M virt -cpu cortex-a72 -smp "$n" -semihosting $mmio "$@" || st=$? ;;
riscv) qemu-system-riscv64 -M virt -bios none $mmio "$@" || st=$? ;;
esac
exit $st
