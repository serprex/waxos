#!/bin/sh
# Makes a dir with a waxos of its own, whose files last. It needs nothing of this repo after that, & can be moved
#   ./seed.sh DIR                  for QEMU. Then DIR/run.sh starts it
#   ./seed.sh -l LAYER DIR         with this layer or candle, waxwing if not given. See build.sh
#   CPU=linux ./seed.sh DIR        CPU is as run.sh has it: x86 if not set, linux, arm64, riscv or wasm
# waxwing & candles come with fetch & btget, which wick gets sources & candles with. One on another os, as plan9, doesn't, as they can't run there.
# With linux & wasm its files are this computer's own, in DIR/root, so DIR/root/bin/sh is /bin/sh. With the others they're in a disk image, DIR/volume.
# When DIR has files already they're kept as they are, & only the kernel & run.sh are new. To start afresh, remove root or volume first
set -e
from=$PWD
cd "$(dirname "$0")"
. boot/tape.sh
usage() { sed -n '/^#   /s/^# *//p' seed.sh >&2; exit 2; }
cpu=${CPU:-x86} layer=waxwing
while getopts l: o; do
	case $o in
	l) layer=$OPTARG ;;
	*) usage ;;
	esac
done
shift $((OPTIND - 1))
[ $# = 1 ] && [ -n "$1" ] || usage
case $cpu in
x86 | linux) seed=seed seedcpu=x86 ;;
arm64 | riscv) seed=seed-$cpu seedcpu=$cpu ;;
wasm) seed= seedcpu=js ;;
*) echo "seed.sh: CPU is x86, linux, arm64, riscv or wasm" >&2; exit 2 ;;
esac
case $1 in /*) dir=$1 ;; *) dir=$from/$1 ;; esac
mark="# made by waxos's seed.sh"
if [ -e "$dir/run.sh" ] && [ "$(sed -n 2p "$dir/run.sh")" != "$mark" ]; then
	echo "seed.sh: $dir/run.sh is something else" >&2
	exit 1
fi
# prints the os layer that candle $1 needs, if it does
os_for() {
	f=candles/$1/candle.sh
	[ -f "$f" ] || f=$CANDLES/$1/candle.sh
	[ -f "$f" ] || return 0
	for n in $(needs=; . "$f"; echo $needs); do
		if [ -f "layers/$n/layer" ]; then sed -n "s/^os .*/$n/p" "layers/$n/layer"; else (os_for "$n"); fi
	done
}
if [ "$layer" = waxwing ] || [ -f "candles/$layer/candle.sh" ] || [ -f "$CANDLES/$layer/candle.sh" ]; then
	[ "$(os_for "$layer")" ] || layer=$layer+fetch+btget
fi
CPU=$cpu ./run.sh -n -l "$layer"
out=out/waxos/$layer
# what files last by is up to its os
os=$(sed -n 's/^os //p' "$out/steps" | tail -n 1)
case $cpu in linux | wasm) lasts=real ;; *) lasts=save ;; esac
if ! grep -q "^export $lasts\$" "$os"; then
	echo "seed.sh: no file would last: $os doesn't export $lasts" >&2
	exit 1
fi
mkdir -p "$dir"
dir=$(cd "$dir" && pwd -P)
t=$(mktemp -d "$dir/.new.XXXXXX")
trap 'rm -rf "${t:?}"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

{ texts_of $cpu $seedcpu; os_of "$layer"; } >"$t/boot"
case $cpu in
linux | wasm)
	# only what the kernel is made from. All else is in root
	kernel_in "$t/k1" "$layer"
	tar --format=ustar -cf "$t/files.tar" -C "$t/k1" src
	if [ -e "$dir/root" ]; then echo "seed.sh: $dir/root is there already, & stays as it is" >&2
	else
		cp -Rp "$out/root" "$t/root"
		mv "$t/root" "$dir/root"
	fi ;;
*)
	# run.sh makes the volume, which gets these when it's first used
	cp "$out/files.tar" "$t/"
	[ ! -e "$dir/volume" ] || echo "seed.sh: $dir/volume is there already, & stays as it is" >&2 ;;
esac
if [ $cpu = wasm ]; then
	mkdir -p "$t/node/boot/seed/js" "$t/node/js"
	cp boot/seed/js/node.js boot/seed/js/seed.js "$t/node/boot/seed/js/"
	cp js/net.js js/os.js js/real.js "$t/node/js/"
	rm -rf "$dir/node"
	mv "$t/node" "$dir/node"
else cp "$out/$seed" "$t/seed"; fi
{
	printf '#!/bin/sh\n%s\n' "$mark"
	sed 1d boot/dir.sh | sed "s/^cpu=\$/cpu=$cpu/"
} | awk '$0 == ". boot/host.sh" { while ((getline l <"boot/host.sh") > 0) print l; next } { print }' >"$t/run.sh"
chmod +x "$t/run.sh"
for f in boot files.tar seed run.sh; do
	[ ! -f "$t/$f" ] || mv "$t/$f" "$dir/$f"
done
echo "$dir/run.sh starts it"
