#!/bin/sh
# Builds waxos & boots it in QEMU, with the serial console on this terminal.
#   ./run.sh                       the posix layer (sh, once it has one)
#   ./run.sh -l demo               the demo layer: wash, help, awk & Lua. See layers/ & plans/POSIX.md
#   ./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status
#   ./run.sh -n                    only build: the root is in target/waxos/LAYER/root
#   STRACE=1 ./run.sh ..           log each syscall waxhost makes
#   QEMUFLAGS=.. ./run.sh ..       more flags for QEMU, as -monitor or -s
# A layer is a dir in layers/ with a layer.conf:
#   needs a b    layers put in first; a later layer can replace their files
#   init cmd     what waxhost runs when it's given no command, kept in /etc/waxos/init
#   ext .wasm    the extension the tools get in /bin (the top layer's is used), none by default
# Of each layer, in the initrd:
#   root/        as is, at /
#   user/*.wa    built with wawk's assembler to /bin; user/*.wat & scripts (#!) go to /bin as they are
#   build.sh     run with the root & the extension, for other files the layer makes
#   the source   at /src/LAYER, so waxos can rebuild the tools
set -e
cd "$(dirname "$0")"
layer=posix
build_only=
while getopts l:n o; do
	case $o in
	l) layer=$OPTARG ;;
	n) build_only=1 ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))

# the layers in the order they go in, each after those it needs
order=
add() {
	case " $order " in *" $1 "*) return ;; esac
	[ -f "layers/$1/layer.conf" ] || { echo "run.sh: no layer $1" >&2; exit 1; }
	for n in $(sed -n 's/^needs //p' "layers/$1/layer.conf"); do add "$n"; done
	order="$order $1"
}
add "$layer"
ext=$(sed -n 's/^ext //p' "layers/$layer/layer.conf")

cargo build --release -q -p waxhost --target x86_64-unknown-linux-musl
cargo build --release -q -p waxkernel --target x86_64-unknown-none
out=target/waxos/$layer
root=$out/root
rm -rf $root
mkdir -p $root/tmp $root/bin $root/lib $root/src $root/etc/waxos
strip -o $root/waxhost target/x86_64-unknown-linux-musl/release/waxhost

# puts file f at dest, saying so when it replaces another layer's
put() {
	[ -e "$2" ] && echo "run.sh: $l replaces ${2#$root}" >&2
	mkdir -p "$(dirname "$2")"
	cp "$1" "$2"
}
for l in $order; do
	d=layers/$l
	if [ -d $d/root ]; then
		(cd $d/root && find . -type f) | while read -r f; do put "$d/root/$f" "$root/${f#./}"; done
	fi
	for f in $d/user/*; do
		[ -f "$f" ] || continue
		n=$(basename "$f")
		case $n in
		*.wa)
			n=${n%.wa}
			[ -e "$root/bin/$n$ext" ] && echo "run.sh: $l replaces /bin/$n$ext" >&2
			LC_ALL=C awk -f wawk/rt/make.awk "$f" "$root/bin/$n$ext"
			# make.awk also writes a .d file for ninja
			rm -f "$root/bin/$n$ext.d"
			;;
		*.wat) [ -n "$ext" ] && put "$f" "$root/bin/$n" || put "$f" "$root/bin/${n%.wat}" ;;
		# a script starts with #!
		*) put "$f" "$root/bin/$n" ;;
		esac
	done
	# the source, but not the root's files, which are in the root already
	mkdir -p $root/src/$l
	(cd $d && find . -type f ! -path './root/*') | while read -r f; do
		mkdir -p "$(dirname "$root/src/$l/$f")"
		cp "$d/$f" "$root/src/$l/$f"
	done
	if [ -f $d/build.sh ]; then sh $d/build.sh "$root" "$ext"; fi
	init=$(sed -n 's/^init //p' $d/layer.conf)
	if [ -n "$init" ]; then echo "$init" >$root/etc/waxos/init; fi
done
chmod +x $root/bin/*
tar --format=ustar -C $root -cf $out/initrd.tar .
[ -n "$build_only" ] && exit 0

append="${STRACE:+strace}"
if [ $# -gt 0 ]; then
	# the kernel splits what follows -- on spaces, with '..' quoting
	append="$append --"
	for a in "$@"; do append="$append '$a'"; done
fi
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
set +e
qemu-system-x86_64 $accel $QEMUFLAGS -m 2G -no-reboot -display none -serial stdio \
	-device isa-debug-exit,iobase=0xf4,iosize=1 \
	-kernel target/x86_64-unknown-none/release/waxkernel -initrd $out/initrd.tar -append "$append"
st=$?
# isa-debug-exit makes QEMU exit with (status << 1) | 1
[ $((st & 1)) = 1 ] && st=$((st >> 1))
exit $st
