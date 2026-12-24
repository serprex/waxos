#!/bin/sh
# Builds waxos & boots it in QEMU, with the serial console on this terminal.
#   ./run.sh                       Waxwing, the distro, & its sh
#   ./run.sh -l LAYER              pick a layer, or a candle. build.sh builds them, & says what's in one
#   ./run.sh -l lua                straight into the candle's run, here Lua's prompt. With -- sh it's sh, with the candle there
#   ./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status, or 127 if that's more
#   CPU=linux ./run.sh -r DIR      with this computer's own DIR in it, at its own path, where commands start. What they change there
#                                  changes for real. -r DIR:AT has it at AT instead, as long as there's nothing there yet, & commands start
#                                  where they do without it. There can be more than one -r, & the last DIR is where they start
#   CPU=linux ./run.sh -g FILE     the last picture a program showed on the screen goes to FILE, as PPM, once it's done with that
#   CPU=linux ./run.sh -a FILE     all sound goes to FILE, as WAV, as fast as it would be heard. Without -g & -a programs have no screen or sound
#   ./run.sh -d -l doom            with a window for programs' screen, keys & mouse, & with sound. When a program wants to
#                                  hold the mouse, a click in the window lets it, & ctrl+alt+G ends that. ctrl+alt+F fills the screen
#                                  Gamepads that are there are waxos's till it ends. PADS='/dev/input/event7 ..' says which, & PADS= has none
#   AUDIO=wav,path=FILE ./run.sh -d ..    the sound goes to FILE instead. It's what QEMU's -audiodev takes, less the id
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
display=
while getopts a:dg:l:npqr:w o; do
	case $o in
	a | g)
		case $cpu in linux | wasm) ;; *) echo "run.sh: -$o is only for CPU=linux & wasm" >&2; exit 2 ;; esac
		case $OPTARG in /*) ;; *) OPTARG=$from/$OPTARG ;; esac
		case $o in a) name=sound ;; g) name=screen ;; esac
		reals="$reals$name $(word "$OPTARG")
" ;;
	r)
		case $cpu in linux | wasm) ;; *) echo "run.sh: -r is only for CPU=linux & wasm" >&2; exit 2 ;; esac
		case $OPTARG in *:/*) at=${OPTARG##*:} dir=${OPTARG%:*} ;; *) at= dir=$OPTARG ;; esac
		dir=$(cd "$from" && cd -- "$dir" && pwd -P)
		[ -n "$at" ] || at=$dir start=$dir
		reals="${reals}real $(word "$dir") $(word "$at")
" ;;
	d)
		case $cpu in linux | wasm) echo "run.sh: -d is not for CPU=linux & wasm" >&2; exit 2 ;; esac
		display=1 ;;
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
# those we can read. Linux says what buttons each device has as 64-bit words, the last first, & a gamepad has number 0x130
gamepads() {
	for f in /sys/class/input/event*; do
		if [ -r "/dev/input/${f##*/}" ] && awk '{ exit !(NF > 4 && $(NF - 4) ~ /[13579bdf]............$/) }' "$f/device/capabilities/key" 2>/dev/null; then echo "/dev/input/${f##*/}"; fi
	done | head -n 4
}
screen="-display none"
if [ -n "$display" ]; then
	case $cpu in x86) qemu=x86_64 bus=pci ;; arm64) qemu=aarch64 bus=device ;; riscv) qemu=riscv64 bus=device ;; esac
	# GTK's window can't hold the mouse on Wayland: it stops at the edges
	window=gtk,zoom-to-fit=on
	! qemu-system-$qemu -display help | grep -qx sdl || window=sdl
	screen="-display $window -device virtio-gpu-$bus -device virtio-keyboard-$bus -device virtio-tablet-$bus -device virtio-mouse-$bus"
	[ $cpu != x86 ] || screen="-vga none $screen"
	for p in ${PADS-$(gamepads)}; do screen="$screen -device virtio-input-host-$bus,evdev=$p"; done
	# with none of these there's no sound
	[ -n "$AUDIO" ] || AUDIO=$(qemu-system-$qemu -audiodev help | grep -x -m 1 -e pipewire -e pa -e alsa) || :
	[ -z "$AUDIO" ] || screen="$screen -audiodev $AUDIO,id=snd -device virtio-sound-$bus,audiodev=snd,streams=1"
fi
# QEMUFLAGS come last, so they can change the others
set -- -m 2G -no-reboot $screen -serial mon:stdio -netdev "user,id=net$HOSTFWD" -kernel "$out/$seed" -initrd "$tape" $QEMUFLAGS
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
