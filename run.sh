#!/bin/sh
# Builds waxos & boots it in QEMU, with the serial console on this terminal.
#   ./run.sh                       the posix layer, & its sh
#   ./run.sh -l LAYER              pick a layer. build.sh builds them, & says what's in one
#   ./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status
#   ./run.sh -n                    only build: the root is in target/waxos/LAYER/root
#   ./run.sh -w                    only build the web page, with web/build.sh
#   ./run.sh -w -l posix -l lua    a web page with a menu of layers. The first is the default, & names the dir
#   ./run.sh -b ..                 build with nothing but waxhost, see boot/. Slower, & gives the same files
#   STRACE=1 ./run.sh ..           log each syscall waxhost makes
#   QEMUFLAGS=.. ./run.sh ..       more flags for QEMU, as -monitor or -s
set -e
cd "$(dirname "$0")"
layers=
build_only=
web=
boot=
while getopts bl:nw o; do
	case $o in
	l) case " $layers " in *" $OPTARG "*) ;; *) layers="$layers $OPTARG" ;; esac ;;
	n) build_only=1 ;;
	w) web=1 ;;
	b) boot=-b ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))
layers=${layers:-posix}
[ -z "$web" ] || exec sh web/build.sh $boot $layers
layer=${layers# }
case $layer in *" "*) echo "run.sh: only -w takes more than one layer" >&2; exit 2 ;; esac

cargo build --release -q -p waxhost --target x86_64-unknown-linux-musl
cargo build --release -q -p waxkernel --target x86_64-unknown-none
sh ./build.sh $boot "$layer"
# the initrd is the root & /waxhost
out=$PWD/target/waxos/$layer
strip -o "$out/waxhost" target/x86_64-unknown-linux-musl/release/waxhost
tar --format=ustar -cf "$out/initrd.tar" -C "$out/root" . -C "$out" ./waxhost
[ -z "$build_only" ] || exit 0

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
	-kernel target/x86_64-unknown-none/release/waxkernel -initrd "$out/initrd.tar" -append "$append"
st=$?
# isa-debug-exit makes QEMU exit with (status << 1) | 1
[ $((st & 1)) = 1 ] && st=$((st >> 1))
exit $st
