#!/bin/sh
# Runs tests with a k1 that marks what ran, then writes out/cover/coverage.html: which of k1's code did, & which ways its branches went
#   ./cover/run.sh ./run.sh -l posix/test             any command from the top dir. CPU is linux
#   ./cover/run.sh ./kernel/test/test.sh linux        more tests add to it, as long as k1's source is the same
#   CPU=x86 ./cover/run.sh ./kernel/test/test.sh x86  or arm64, riscv & wasm. The page has all CPUs together
#   ./cover/run.sh                                    only writes it again
#   rm out/cover/*/marks                              starts over
# COVER=CPU has tapes with that CPU's k1 built from main/ here, by a wa that adds the marks: see boot/tape.sh & wa.wa. An ordinary k1 & wa have nothing of this.
# On Linux & in node k1 writes them to fd 3 when it ends, & in QEMU to a console that adds them to the file: see virtio.wa. There can't be blanks in its path then
# All else is built in out/ as always. ./run.sh -q with no command starts the k1 with marks after this, until the next build.
# What a build makes k1 do is in it too, if CPU is linux. jit/ has what ran in k1's own compiler or in the one k1 makes with it, which compiles all else: see compiler/
# A k1 that's killed gives no marks
set -e
cd "$(dirname "$0")/.."
cpu=${CPU:-linux}
case $cpu in x86 | linux | arm64 | riscv | wasm) ;; *) echo "cover/run.sh: CPU is x86, linux, arm64, riscv or wasm" >&2; exit 2 ;; esac
top=$PWD/out/cover
out=$top/$cpu
mkdir -p "$out"
# each build makes ops.wa, from ops/
sum_of() {
	j=$1
	[ $1 != linux ] || j=x86
	cat $(ls kernel/*.wa kernel/$1/*.wa kernel/ops/*.wa jit/*.wa jit/$j/*.wa layers/os/*.wa boot/wa.w0 cover/*.wa cover/*/*.wa | grep -v "^kernel/$1/ops.wa") | cksum
}
sum=$(sum_of $cpu)
if [ "$(cat "$out/sum" 2>/dev/null)" != "$sum" ]; then
	rm -f "$out/sum" "$out/marks" "$out/lines" "$out/compiler"
	# what each mark is for. On wasm the engine compiles k1, so there's no compiler as a module
	c=
	[ $cpu = wasm ] || c="&& /tmp/wa cover/compiler/$cpu.wa /tmp/c.wasm out/cover/$cpu/compiler"
	[ $cpu != linux ] || c="&& /tmp/wa cover/compiler/x86.wa /tmp/c.wasm out/cover/linux/compiler"
	./boot/k1.sh sh -c "wa cover/wa.wa /tmp/wa && chmod +x /tmp/wa && /tmp/wa cover/main/$cpu.wa /tmp/k1.wasm out/cover/$cpu/lines $c"
	[ -s "$out/lines" ] && { [ $cpu = wasm ] || [ -s "$out/compiler" ]; } || { echo "cover/run.sh: wa made no marks" >&2; exit 1; }
	echo "$sum" >"$out/sum"
fi
console="-device virtio-serial-device"
[ $cpu != x86 ] || console="-device virtio-serial-pci,disable-legacy=on"
case $cpu in
x86 | arm64 | riscv) QEMUFLAGS="$QEMUFLAGS -global virtio-mmio.force-legacy=false -chardev file,id=cover,path=$out/marks,append=on $console -device virtconsole,chardev=cover" ;;
esac
export QEMUFLAGS
st=0
[ $# = 0 ] || COVER=$cpu CPU=$cpu "$@" 3>>"$out/marks" || st=$?
# marks are only for the source they were made from
if [ "$(sum_of $cpu)" != "$sum" ]; then rm -f "$out/marks"; echo "cover/run.sh: k1's source changed meanwhile" >&2; exit 1; fi
if [ $# != 0 ] && [ ! -s "$out/marks" ]; then echo "cover/run.sh: no k1 left any marks" >&2; exit 1; fi
have=
for a in linux x86 arm64 riscv wasm; do
	if [ -s "$top/$a/marks" ] && [ "$(cat "$top/$a/sum" 2>/dev/null)" = "$(sum_of $a)" ]; then have="$have $a"; fi
done
[ -n "$have" ] || { echo "cover/run.sh: there are no marks" >&2; exit 1; }
awk -v html="$top/coverage.html" -f cover/report.awk $have
exit $st
