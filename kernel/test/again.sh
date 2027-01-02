#!/bin/sh
# Tests ../again.wa: programs whose funcs all get hot at the first sample, with room for only 2 in the list, so that it's often full.
# They have to give what they do in node, also when they end, or k1 does, while the thread is at work
#   ./kernel/test/again.sh [linux x86]     from the top dir
#   CPUS="1 4" ..     with how many cores
set -e
host=$PWD/boot/js/host.js out=$PWD/out/boot
. boot/tape.sh
export LC_ALL=C WAXBIN="$out/bin"
./boot/boot.sh "$host" "$out"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/root/bin"
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
# hotK: 40 funcs that take about 1 ms each, & as long to compile, or the list would never be full. Every 5th uses a struct, which k2jit leaves to k1jit,
# so the thread's compiler ends with a trap
for k in 0 1 2 3; do
	awk -v k=$k 'BEGIN {
		print "import func fd_write:i32 \"wasi_snapshot_preview1\" \"fd_write\" fd:i32 iov:i32 n:i32 res:i32\ntype pair struct { mut a:i32 mut b:i32 }"
		print "memory ram 2\nexport ram \"memory\"\nexport _start"
		for (i = 0; i < 40; i++) {
			printf "func f%d:i32 x:i32\n\tlocal i:i32\n", i
			if (i % 5 == 4) {
				printf "\tx 1 struct.new pair let p\n\tfor i 200000 do p p.a %d * i + =.a p p.b p.a 7 >>u ^ =.b end\n\tp.a p.b +\nend\n", 2 * (i * 31 + k) + 5
			} else {
				print "\tfor i 1500 do"
				for (j = 0; j < 200; j++) printf "\t\tx %d * i + x %d >>u ^ =x i %d + 1023 & 2 << 4096 + x i32.store\n", 2 * (i * 37 + k + j) + 3, (i + j) % 13 + 3, j
				print "\tend\n\tx i 1 - 1023 & 2 << i32.load offset=4096 +\nend"
			}
		}
		print "func _start\n\tlocal r:i32 n:i32\n\t1 let x\n\tfor r 12 do"
		for (i = 0; i < 40; i++) print "\t\tx f" i "/1 =x"
		print "\tend\n\t# 8 letters\n\tfor n 8 do 64 n + x n 2 << >>u 15 & 97 + i32.store8 end\n\t72 10 i32.store8\n\t0 64 i32.store 4 9 i32.store 1 0 1 8 fd_write/4 drop\nend"
	}' >"$t/hot$k.wa"
	"$host" wa "$t/hot$k.wa" "$t/root/bin/hot$k"
	WAXBIN="$t/root/bin" "$host" hot$k >"$t/want$k"
done
mkdir "$t/src"
tar -cf - $kernel_src | tar -xf - -C "$t/src"
# one CPU CORES: runs the tape
one() {
	a=$1 c=$2 said=$t/said.$1.$2 st=0 want=0
	case $a in
	linux) CPUS=$c timeout 60 "$t/seed" "$t/$a.tape" </dev/null >"$said" 2>&1 || st=$? ;;
	# QEMU has its own way to say 0
	x86) want=1; timeout 60 qemu-system-x86_64 $accel -smp $c -m 256M -device isa-debug-exit,iobase=0xf4,iosize=1 -no-reboot -display none -monitor none \
		-serial "file:$said" -kernel "$t/seed" -initrd "$t/$a.tape" || st=$? ;;
	esac
	[ $st = $want ] || { echo "$a, $c cores: it ended with $st"; return 1; }
	grep -v 'bytes free$' "$said" | diff "$t/want" - || { echo "$a, $c cores: programs differ"; return 1; }
	# nothing is in use, & the second time leaves as much as the first
	grep 'bytes free$' "$said" >"$said.free"
	awk '$11 != 0 { bad = 1 } NR == 2 { left = $18; mib = $14 } NR == 4 && $14 == mib && $18 + 64 < left { bad = 1 } END { exit bad || NR != 4 }' "$said.free" ||
		{ echo "$a, $c cores: something leaks"; cat "$said.free"; return 1; }
	echo "ok again: $a, $c cores"
}
cat "$t"/want[0-3] "$t"/want[0-3] "$t/want0" >"$t/want"
seed_of x86 >"$t/seed"
chmod +x "$t/seed"
runs=
for a in ${*:-linux x86}; do
	printf 'const HOTAT=1\nconst AGAINMOST=2\ninclude "%s"\n' "$(main_of $a)" >"$t/src/$a.wa"
	# most start while the thread does funcs of the one before. The last thing k1 does is end while it's at work
	{
		texts_of $a x86 $a.wa
		os_of
		for i in 1 2; do for k in 0 1 2 3; do echo "/bin/hot$k"; done; printf 'cache\nevict\ncache\n'; done
		echo /bin/hot0
		printf '\0'
		tar --format=ustar -cf - -C "$t/src" $a.wa kernel jit layers boot cover -C "$t/root" bin
	} >"$t/$a.tape"
	for c in ${CPUS:-1 4}; do one $a $c & runs="$runs $!"; done
done
bad=0
for r in $runs; do wait $r || bad=1; done
exit $bad
