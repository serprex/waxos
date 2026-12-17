#!/bin/sh
# Builds waxos & boots it in QEMU, with the serial console on this terminal.
#   ./run.sh                       the waxos shell
#   ./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status
#   STRACE=1 ./run.sh ..           log each syscall waxhost makes
#   QEMUFLAGS=.. ./run.sh ..       more flags for QEMU, as -monitor or -s
# Files under root/ go in the initrd, so they're in waxos at /. So do:
#   /bin   the tools in user/, built from .wa with wawk's assembler, .wat as is
#   /lib   wawk.wasm & luwa.wasm, built from the wawk & luwa submodules
#   /src   the source of the tools & wawk, so waxos can rebuild them
set -e
cd "$(dirname "$0")"
cargo build --release -q -p waxhost --target x86_64-unknown-linux-musl
cargo build --release -q -p waxkernel --target x86_64-unknown-none
# luwa builds with host lua & node
ninja -C luwa >/dev/null
out=target/waxos
rm -rf $out/root
mkdir -p $out/root/tmp
cp -r root/. $out/root/
strip -o $out/root/waxhost target/x86_64-unknown-linux-musl/release/waxhost
mkdir -p $out/root/bin $out/root/lib $out/root/src/user $out/root/src/wawk/rt
for f in user/*.wa; do
	n=$(basename "$f" .wa)
	# wasi.wa is included by the others
	[ "$n" = wasi ] || LC_ALL=C awk -f wawk/rt/make.awk "$f" "$out/root/bin/$n.wasm"
done
cp user/*.wat $out/root/bin/
# awk & lua are other names for the shims that run wawk & luwa
cp $out/root/bin/wawk.wasm $out/root/bin/awk.wasm
cp $out/root/bin/luwa.wasm $out/root/bin/lua.wasm
cp user/* $out/root/src/user/
LC_ALL=C awk -f wawk/rt/make.awk wawk/rt/main.wa $out/root/lib/wawk.wasm
# make.awk also writes a .d file for ninja
rm -f $out/root/bin/*.d $out/root/lib/*.d
cp luwa/rt.wasm $out/root/lib/luwa.wasm
cp wawk/rt/* $out/root/src/wawk/rt/
tar --format=ustar -C $out/root -cf $out/initrd.tar .
append="${STRACE:+strace}"
if [ "$1" = "--" ]; then
	shift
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
