#!/bin/sh
# Builds waxos & boots it in QEMU, with the serial console on this terminal.
#   ./run.sh                       waxwing+fetch+btget
#   ./run.sh -l LAYER              pick a layer, or a candle. build.sh builds them, & says what's in one
#   ./run.sh -l lua                straight into the candle's run, here Lua's prompt. With -- sh it's sh, with the candle there
#   ./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status, or 127 if that's more. It starts in /, & sh in /root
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
#   ./run.sh -u ..                 starts it from UEFI firmware, as a PC does. OVMF=FILE says where that is
#   ./run.sh -u -n                 leaves out/waxos/LAYER/uefi, which goes on a USB stick with FAT for a PC with Secure Boot off
#   ./run.sh -n                    only build: the root is in out/waxos/LAYER/root, & what QEMU boots next to it
#   ./run.sh -q ..                 quick: builds nothing, & uses what the last ./run.sh -n for that layer & CPU left
#   ./run.sh -w                    only build the web page, with js/build.sh
#   ./run.sh -w -l posix -l lua    a web page with a menu of layers. The first is the default, & names the dir
# ^C goes to waxos. ^A x stops QEMU
#   CPU=arm64 ./run.sh ..         or riscv, emulated by QEMU. x86 if not set
#   CPU=linux ./run.sh ..         without QEMU: the x86 seed runs as a program, with all else the same. ^C goes to waxos there too
#   CPU=wasm ./run.sh ..          in node, where k1 is wasm & so is what it compiles programs to. -r works there too
#   CPU=waxos ./run.sh ..         in waxos in waxos: the k1 of CPU=wasm is a program in that of CPU=linux. -r, -g & -a work there too
#   MEMORY=256 ./run.sh ..         how many MiB waxos has with CPU=wasm & waxos, 2048 at most, 1024 if not set
# CPU=linux, wasm & waxos have this computer's network. What listens on 0.0.0.0 in waxos can be reached from outside.
# x86, arm64 & riscv have the one QEMU makes, where 10.0.2.2 is this computer
#   HOSTFWD=,hostfwd=tcp::8080-:80 ./run.sh ..   what listens on port 80 there can be reached at 8080 here
#   CPUS=1 ./run.sh ..             how many cores, all of this computer's if not set. arm64 has 8 at most, & wasm 1 so far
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
waxos) seed=seed tape=tape-waxos seedcpu=x86 ;;
*) echo "run.sh: CPU is x86, linux, arm64, riscv, wasm or waxos" >&2; exit 2 ;;
esac
layers=
build_only=
quick=
web=
profile=
reals=
outs= nreal=0	# for CPU=waxos, what the one outside is told
start=
display= volume= uefi=
while getopts a:dg:l:npqr:uw o; do
	case $o in
	a | g)
		case $cpu in linux | wasm | waxos) ;; *) echo "run.sh: -$o is only for CPU=linux, wasm & waxos" >&2; exit 2 ;; esac
		case $OPTARG in /*) ;; *) OPTARG=$from/$OPTARG ;; esac
		case $o in a) name=sound ;; g) name=screen ;; esac
		line="$name $(word "$OPTARG")
"
		if [ $cpu = waxos ]; then outs=$outs$line; else reals=$reals$line; fi ;;
	r)
		case $cpu in linux | wasm | waxos) ;; *) echo "run.sh: -r is only for CPU=linux, wasm & waxos" >&2; exit 2 ;; esac
		case $OPTARG in *:/*) at=${OPTARG##*:} dir=${OPTARG%:*} ;; *) at= dir=$OPTARG ;; esac
		dir=$(cd "$from" && cd -- "$dir" && pwd -P)
		[ -n "$at" ] || at=$dir start=$dir
		if [ $cpu = waxos ]; then
			nreal=$((nreal + 1))
			outs="${outs}real $(word "$dir") /real$nreal
"
			dir=/real$nreal
		fi
		reals="${reals}real $(word "$dir") $(word "$at")
" ;;
	d)
		case $cpu in linux | wasm | waxos) echo "run.sh: -d is not for CPU=linux, wasm & waxos" >&2; exit 2 ;; esac
		display=1 ;;
	l) case " $layers " in *" $OPTARG "*) ;; *) layers="$layers $OPTARG" ;; esac ;;
	n) build_only=1 ;;
	p)
		[ $cpu != waxos ] || { echo "run.sh: -p is not for CPU=waxos" >&2; exit 2; }
		profile=1 ;;
	q) quick=1 ;;
	u)
		[ $cpu = x86 ] || { echo "run.sh: -u is only for CPU=x86" >&2; exit 2; }
		uefi=1 ;;
	w) web=1 ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))
# the page has no network, so it goes without fetch & btget
[ -z "$web" ] || exec ./js/build.sh ${layers:-waxwing}
layers=${layers:-waxwing+fetch+btget}
layer=${layers# }
case $layer in *" "*) echo "run.sh: only -w takes more than one layer" >&2; exit 2 ;; esac

out=$PWD/out/waxos/$layer
if [ -z "$quick" ]; then
	./build.sh "$layer"
	if [ $cpu = waxos ]; then
		# what waxos in waxos is made of: the seed, k1 & what built it
		mkdir -p out/waxos/in
		./boot/k1.sh sh -c 'cd out/waxos/in && wa ../../../boot/seed/waxos/seed.wa seed.new && chmod +x seed.new && mv seed.new seed &&
			wa ../../../kernel/wasm/main.wa k1.new && mv k1.new k1.wasm && cp /bin/wa wa.new && mv wa.new wa.wasm'
	fi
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
	[ $cpu = waxos ] || texts_of $cpu $seedcpu ${profile:+src/waxos/kernel/profile/$cpu.wa}
	os_of "$layer"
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
[ -z "$uefi" ] || [ -n "$quick" ] || uefi_dir "$out/uefi" "$out/$tape"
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
if [ $cpu = waxos ]; then
	t=$(mktemp)
	trap 'rm -f "$t"; [ "$tape" = "$out/tape-waxos" ] || rm -f "$tape"' EXIT
	inner_of "$PWD/out/waxos/in" "$tape" "$outs" >"$t"
	"$out/seed" "$t" || st=$?
	exit $st
fi
if [ $cpu = linux ]; then
	if [ -n "$p" ]; then ./boot/boot.sh boot/js/host.js out/boot; ./kernel/linux/prof.sh boot/js/host.js out/boot "$out/$seed" "$tape" || st=$?
	else "$out/$seed" "$tape" || st=$?; fi
	exit $st
fi
if [ -n "$uefi" ]; then
	uefi=$(mktemp -d)
	trap 'rm -r "$uefi"; [ "$tape" = "$out/tape" ] || rm -f "$tape"' EXIT
	uefi_dir "$uefi" "$tape"
fi
qemu $cpu "$out/$seed" "$tape" || st=$?
exit $st
