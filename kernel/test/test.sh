#!/bin/sh
# Tests what's here in .wa:
#   - heap.wa by itself, in node
#   - cache.wa by itself: in node, then in QEMU, where the seed & k0 build & run it
#   - the kernel, main.wa: it's built the same way, runs the commands below, & they have to give what they do in node, see want.sh
#   - grow.wa: a shared memory that grows while other cores use it
#   - push.wa: many programs at a time, with so little RAM that they push each other's code out
#   - many programs at a time, fork, threads, link.txt's plugins, awk's tests, math & jit/test/gc.awk's random modules (these need wasm-tools, & SEEDS="FROM TO" picks others)
#     in the kernel, as is & with all that can move moved whenever a program asks for something
#   - all that on each CPU, as a program on Linux, as wasm in node, & as that in waxos on Linux
#   ./kernel/test/test.sh [x86 linux arm64 riscv wasm waxos]     from the top dir
#   CPUS=1 ./kernel/test/test.sh ..     how many cores all but wasm have, 4 if not set. arm64 has 8 at most
set -e
host=$PWD/boot/js/host.js out=$PWD/out/boot
. boot/tape.sh
./boot/boot.sh "$host" "$out"
cpus=${*:-x86 linux arm64 riscv wasm waxos}
export LC_ALL=C WAXBIN="$out/bin"
# in the top dir, as want.sh has to see it
t=$(mktemp -d "$PWD/out/ktest.XXXXXX")
trap 'rm -rf "$t"' EXIT
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
# on Linux the seed & k0 are x86's, also with another waxos in there
dir() { case $1 in linux | waxos) echo boot/seed/x86 ;; *) echo boot/seed/$1 ;; esac; }
for a in $cpus; do
	[ $a != wasm ] || continue
	"$host" h0 <$(dir $a)/seed.h0 >"$t/seed-$a"
	chmod +x "$t/seed-$a"
done
./kernel/ops/hex.sh "$host" "$out"
./boot/seed/k0.sh "$host" "$out"

# boot CPU NAME: runs the tape NAME-CPU.tape. What it writes goes to NAME-CPU.serial, & how it ended to NAME-CPU.st
boot() {
	st=0
	a=$1 n=$2-$1
	set -- -m 256M -no-reboot -display none -monitor none -serial "file:$t/$n.serial" -kernel "$t/seed-$a" -initrd "$t/$n.tape"
	case $a in
	x86) timeout 300 qemu-system-x86_64 $accel -smp "${CPUS:-4}" -device isa-debug-exit,iobase=0xf4,iosize=1 "$@" $QEMUFLAGS || st=$? ;;
	arm64) timeout 300 qemu-system-aarch64 -M virt -cpu cortex-a72 -smp "${CPUS:-4}" -semihosting "$@" $QEMUFLAGS || st=$? ;;
	# with as much memory as QEMU has. k1 lifts the soft limit for addresses it only sets aside
	linux) (ulimit -Sv 300000; export CPUS=${CPUS:-4}; exec timeout 300 "$t/seed-linux" "$t/$n.tape" </dev/null >"$t/$n.serial" 2>&1) || st=$? ;;
	riscv) timeout 300 qemu-system-riscv64 -M virt -bios none -smp "${CPUS:-4}" "$@" $QEMUFLAGS || st=$? ;;
	wasm) MEMORY=256 timeout 300 boot/seed/js/node.js "$t/$n.tape" </dev/null >"$t/$n.serial" 2>&1 || st=$? ;;
	waxos)
		MEMORY=256 inner_of "$t/in" "$t/$n.tape" >"$t/$n.outer"
		CPUS=${CPUS:-4} timeout 300 "$t/seed-waxos" "$t/$n.outer" </dev/null >"$t/$n.serial" 2>&1 || st=$? ;;
	esac
	echo $st >"$t/$n.st"
}
# texts CPU FILE, as in boot/seed/test.sh: the texts up to what wa is to build
texts() {
	# there the seed is given k1 as it is
	[ $1 != waxos ] || return 0
	for f in boot/h0.h0 boot/h1.h0 boot/w0.h1; do cat $f; printf '\0'; done
	# node needs no k0
	[ $1 = wasm ] || { cat boot/seed/k0.w0 $(dir $1)/k0.w0; printf '\0\0'; }
	wa_of $1; printf '\0'
	printf '%s\0' "$2"
}

case " $cpus " in *" waxos "*)
	mkdir "$t/in"
	"$host" wa boot/seed/waxos/seed.wa "$t/in/seed"
	"$host" wa kernel/wasm/main.wa "$t/in/k1.wasm"
	cp "$out/bin/wa" "$t/in/wa.wasm"
	chmod +x "$t/in/seed" ;;
esac
"$host" wa kernel/test/cache.wa "$t/cache-test"
# it goes to 2
[ "$(WAXBIN=$t "$host" cache-test 2>&1 >/dev/null)" = ok ] || { WAXBIN=$t "$host" cache-test >/dev/null; exit 1; }
echo "ok cache"
"$host" wa kernel/test/heap.wa "$t/heap-test"
[ "$(WAXBIN=$t "$host" heap-test 2>&1 >/dev/null)" = ok ] || { WAXBIN=$t "$host" heap-test >/dev/null; exit 1; }
echo "ok heap"

# The kernel's files. main-test r & u change some, so each run has its own. They go in /bin, & that's where commands start
mkdir -p "$t/main/bin"
"$host" wa kernel/test/main.wa "$t/main/bin/main-test"
"$host" wa kernel/test/multi.wa "$t/main/bin/multi-test"
"$host" wa boot/seed/dump.w0 "$t/main/bin/dump"
cp boot/wa.w0 "$t/main/bin"
cp "$out/bin/wa" "$t/main/bin"
cp "$t/main/bin/main-test" "$t/main/bin/self"
head -c 3000 "$t/main/bin/wa" >"$t/main/bin/cut"
cat >"$t/main/bin/one.wa" <<'E1'
import func fd_write:i32 "wasi_snapshot_preview1" "fd_write" fd:i32 iov:i32 n:i32 res:i32
memory ram 1
export ram "memory"
export _start
data t at=64 "one\n"
func _start 0 64 i32.store 4 4 i32.store 1 0 1 8 fd_write drop end
E1
sed 's/"one/"two/' "$t/main/bin/one.wa" >"$t/main/bin/two.wa"
# more code than is guessed from its size, so it's compiled twice
{
	cat "$t/main/bin/one.wa" | sed '/^func/d'
	echo 'func f:i32 a:i32 b:i32 a'
	awk 'BEGIN { for (i = 0; i < 3000; i++) print "b /s" }'
	echo 'end func _start 97 1 f 64 97 1 f i32.store8 drop 0 64 i32.store 4 4 i32.store 1 0 1 8 fd_write drop end'
} >"$t/main/bin/fat.wa"
cat >"$t/list" <<'E2'
main-test m
main-test n wa
main-test x
wa one.wa prog
prog
prog
wa two.wa prog
prog
wa wa.w0 wa2
wa2 one.wa prog
prog
wa fat.wa fat
fat
fat
main-test 0
main-test l
main-test s
self r prog
self
main-test u prog
main-test u prog
E2
# many programs
n=0
while [ $n -lt 160 ]; do
	cp "$t/main/bin/wa" "$t/main/bin/wa.$n"
	echo "wa.$n one.wa prog.$n"
	[ $((n % 10)) != 0 ] || echo "prog.$n"
	n=$((n + 1))
done >"$t/many"
# the last one & the first
echo "wa.159 two.wa prog.0
prog.0
wa.0 one.wa prog.0
prog.0" >>"$t/many"
# these don't give the same in node. The last one ends with 127, so QEMU does with 255
cat >"$t/own" <<'E3'
cut
main-test d
multi-test n
wa one.wa >red
red
wa two.wa   >red
red
wa one.wa <none >red2
red2
wa one.wa >/bin
nothing
E3
# what a second time should leave as it was
cat >"$t/twice" <<'E4'
wa two.wa prog
prog
main-test n wa
cut
main-test m
wa one.wa prog
prog
E4
{ echo "cd /bin"; cat "$t/list"; echo cache; cat "$t/twice"; echo cache; cat "$t/twice"; echo cache; cat "$t/many"; echo cache; echo main-test g; echo cache; cat "$t/own"; } >"$t/cmds"

# programs that change no files, so all can run at the same time on Linux
mkdir -p "$t/prog/bin" "$t/slow.out" "$t/shake.out"
"$host" wa kernel/test/link.wa "$t/prog/bin/link-test"
"$host" wa kernel/test/fork.wa "$t/prog/bin/fork-test"
"$host" wa kernel/test/thread.wa "$t/prog/bin/thread-test"
"$host" wa kernel/test/range.wa "$t/prog/bin/range-test"
"$host" wa kernel/test/past.wa "$t/prog/bin/past-test"
# the same in a second memory
sed '/^memory ram 1$/a\
memory other 1
/^func access/,/^end/ s/\.\(load\|store\)[0-9a-z_]*/& mem=other/g
s/memory\.grow/& mem=other/' kernel/test/past.wa >"$t/past-other.wa"
"$host" wa "$t/past-other.wa" "$t/prog/bin/past-test-other"
cp "$t/main/bin/multi-test" "$t/prog/bin"
cp kernel/test/link-types.wa "$t"
# the same with a shared memory
sed 's/^memory ram 1$/memory ram 1 0x1000 shared/' kernel/test/range.wa >"$t/range-shared.wa"
"$host" wa "$t/range-shared.wa" "$t/prog/bin/range-test-shared"
sed 's/^memory [a-z]* [12]$/& 0x1000 shared/' kernel/test/fork.wa >"$t/fork-shared.wa"
"$host" wa "$t/fork-shared.wa" "$t/prog/bin/fork-test-shared"
awk -v t="$t" '/^== / { f = t "/" $2 ".wa"; print "include \"link-types.wa\"" >f; next } f { print >f }' kernel/test/link.txt
plugins=$(sed -n 's/^== //p' kernel/test/link.txt)
for p in $plugins; do
	"$host" wa "$t/$p.wa" "$t/prog/bin/$p"
	echo "link-test $p"
done >"$t/again"
echo "link-test all rt all rt cast
link-test all consts missing rt
link-test chain$(printf " chain1 chain2%.0s" $(seq 30))
multi-test p
multi-test k
multi-test c
multi-test t
multi-test e
fork-test
fork-test-shared
thread-test o
thread-test c
thread-test w
thread-test l
thread-test i
thread-test j
thread-test g
thread-test e 0
thread-test e 0 t
thread-test e 1
thread-test e 1 t
thread-test e 2
thread-test e 2 t
thread-test e 3
thread-test e 3 t
range-test 40
range-test 3
range-test-shared 40
range-test-shared 70
range-test 40" >>"$t/again"
# ranges are used again with fewer pages & with more. From 32 on they're not in parts
for n in 1 33 2 65 64 32 40 31 63 3 100; do echo "past-test $n 5 1
past-test $n 24 0
range-test $n
past-test $n 15 1"; done >>"$t/again"
for k in $(seq 0 26); do for d in 0 1 2; do echo "past-test 2 $k $d
past-test-other 2 $k $d"; done; done >>"$t/again"
cp "$out/bin/wawk" "$t/prog/bin/awk"
cp layers/wawk/test/run/*.awk layers/wawk/test/run/*.in "$t/prog/bin"
cp kernel/test/math.awk "$t/prog/bin/math-test.awk"
for f in layers/wawk/test/run/*.awk; do
	n=$(basename $f .awk)
	# it has a pipe
	[ $n != rs ] || continue
	[ -f layers/wawk/test/run/$n.in ] && echo "awk -f $n.awk $n.in" || echo "awk -f $n.awk"
done >>"$t/again"
cat >"$t/prog/bin/objects.awk" <<'E5'
# makes far more than the heap has room for, & keeps enough that it grows
BEGIN {
	for (i = 0; i < 120000; i++) {
		a[i % 30000] = i " " i * 7
		s = substr(s, length(s) > 200 ? 100 : 1) i
	}
	for (i = 0; i < 30000; i++) n += length(a[i])
	print n, length(s), a[29999]
}
E5
# these take too long with shake
echo "awk -f math-test.awk
awk -f objects.awk" >"$t/slow"
: >"$t/progs"
if command -v wasm-tools >/dev/null; then
	"$host" wa kernel/test/load.wa "$t/prog/bin/load-test"
	seq ${SEEDS:-1 16} | xargs -P 8 -I @ sh -c 'awk -v seed=@ -f jit/test/gc.awk >"$1/@.wat" && wasm-tools parse "$1/@.wat" -o "$1/prog/bin/@.wasm"' sh "$t"
	for i in $(seq ${SEEDS:-1 16}); do
		for f in 0 3 7 11 14 18 23; do echo "load-test $i.wasm f$f"; done
	done >>"$t/progs"
else echo "no wasm-tools, so gc.awk's modules aren't tested"; fi
# With shake it takes long, so that's in 4 parts: part K gives each 4th line, from K on
part() { awk -v k=$1 'NR % 4 == k' "$2"; }
for m in prog 0 1 2 3; do for a in $cpus; do
	if [ $m = prog ]; then cp "$t/progs" "$t/once"; cp "$t/again" "$t/both"
	else part $m "$t/progs" >"$t/once"; part $m "$t/again" >"$t/both"; fi
	{
		texts $a $(main_of $a)
		echo "cd /bin"
		[ $m != prog ] && echo shake || cat "$t/slow"
		cat "$t/once" "$t/both"; printf "evict\ncache\n"; cat "$t/both"; printf "evict\ncache\n"
		echo "awk 'BEGIN { exit 5 }'"
		printf '\0'
		tar --format=ustar -cf - kernel/*.wa kernel/*/*.wa jit/*.wa jit/*/*.wa os/*.wa boot/wa.w0 cover/*.wa cover/*/*.wa -C "$t/prog" bin
	} >"$t/$m-$a.tape"
done; done
# push.wa's programs. Each has code of its own: a sum that has to come to its number + 1. Calls make
# more code than an i32.add would, & wa takes no larger programs.
# They have 8 MiB of memory each, which is in the heap too but for Linux. The file is there to take room
mkdir -p "$t/push/bin"
"$host" wa kernel/test/push.wa "$t/push/bin/push-test"
# writes 54 MB. x86 & Linux free the tar at boot, so a file in it takes less room than one that is written later
cat >"$t/fill.wa" <<'E4'
import func fd_write:i32 "wasi_snapshot_preview1" "fd_write" fd:i32 iov:i32 n:i32 res:i32
memory ram 17
export ram "memory"
export _start
func _start
	local i:i32
	0 0x10000 i32.store
	4 1000000 i32.store
	for i 54 do 1 0 1 8 fd_write drop end
end
E4
"$host" wa "$t/fill.wa" "$t/push/bin/fill"
awk -v d="$t/push" 'BEGIN {
	for (k = 0; k < 100; k++) {
		f = sprintf("%s/p%02d.wa", d, k)
		print "import func proc_exit \"wasi_snapshot_preview1\" \"proc_exit\" code:i32\nmemory ram 128\nexport ram \"memory\"\nexport _start\nfunc add:i32 a:i32 b:i32 a b + end" >f
		sum = 0
		for (i = 0; i < 15000; i++) {
			if (i % 1000 == 0) print (i ? "a end\n" : "") "func f" i / 1000 ":i32 a:i32" >f
			c = (i * 7919 + k * 104729) % 1000003
			sum += c
			print "a " c " add =a" >f
		}
		print "a end\nfunc _start\n0" >f
		for (i = 0; i < 15; i++) print "f" i >f
		printf "%.0f - %d + proc_exit end\n", sum % 4294967296, k + 1 >f
		close(f)
	}
}'
for p in "$t"/push/p*.wa; do echo "$p $t/push/bin/$(basename "$p" .wa)"; done | xargs -n 2 -P 8 "$host" wa
for a in $cpus; do
	# os can't start with a larger file on Linux, so it runs more of them. So does wasm, where less is kept of code
	case $a in linux) mb=54 n=400 ;; wasm | waxos) mb=50 n=400 ;; x86) mb=50 n=200 ;; *) mb=60 n=200 ;; esac
	case $a in linux | x86) fill='fill >more\n' ;; *) fill= ;; esac
	head -c ${mb}000000 /dev/zero >"$t/push/bin/pad"
	{
		texts $a $(main_of $a)
		printf "cd /bin\n${fill}push-test 100 $n\ncache\nevict\ncache\n\0"
		tar --format=ustar -cf - kernel/*.wa kernel/*/*.wa jit/*.wa jit/*/*.wa os/*.wa boot/wa.w0 cover/*.wa cover/*/*.wa -C "$t/push" bin
	} >"$t/push-$a.tape"
done
mkdir -p "$t/grow"
tar -cf - kernel/*.wa kernel/*/*.wa jit/*.wa jit/*/*.wa os/*.wa boot/wa.w0 cover/*.wa cover/*/*.wa | tar -xf - -C "$t/grow"
for a in $cpus; do
	if [ $a != wasm ] && [ $a != waxos ]; then
		mkdir -p "$t/$a/kernel/test" "$t/$a/kernel/wasm"
		cp kernel/cache.wa "$t/$a/kernel"
		cp kernel/wasm/area.wa "$t/$a/kernel/wasm"
		cp kernel/test/cache.wa "$t/$a/kernel/test"
		# cache-test ends with machine code that stops QEMU
		case $a in x86) n=0 ;; linux) n=1 ;; arm64) n=2 ;; riscv) n=3 ;; esac
		printf 'const CPU %s\ninclude "cache.wa"\n' $n >"$t/$a/kernel/test/quits.wa"
		{ texts $a kernel/test/quits.wa; tar --format=ustar -cf - boot/wa.w0 -C "$t/$a" kernel; } >"$t/cache-$a.tape"
		# the cores do what grow.wa says
		printf 'const TESTGROW 1\ninclude "%s"\n' "$(main_of $a)" >"$t/grow/$a.wa"
		{ texts $a $a.wa; printf '\0'; tar --format=ustar -cf - -C "$t/grow" $a.wa kernel jit os boot cover; } >"$t/grow-$a.tape"
	fi
	{
		texts $a $(main_of $a)
		cat "$t/cmds"
		printf '\0'
		tar --format=ustar -cf - kernel/*.wa kernel/*/*.wa jit/*.wa jit/*/*.wa os/*.wa boot/wa.w0 cover/*.wa cover/*/*.wa -C "$t/main" bin
	} >"$t/main-$a.tape"
done
boots=
for a in $cpus; do
	for m in cache grow push main prog 0 1 2 3; do
		case $a$m in wasmcache | wasmgrow | waxoscache | waxosgrow) ;; *) boot $a $m & boots="$boots $!" ;; esac
	done
done
cat "$t/progs" "$t/again" >"$t/shake"
# what node says is in slow.out, shake.out & want
sh kernel/test/want.sh "$t" & e=$!
wait $e
wait $boots

# ended CPU NAME V: whether k1 ended with V
ended() {
	v=$3
	# QEMU has its own way to say so there
	[ $1 != x86 ] || v=$((v * 2 + 1))
	[ "$(cat "$t/$2-$1.st")" = $v ] && return
	echo "$1 $2: it ended with $(cat "$t/$2-$1.st")"
	tail -c 500 "$t/$2-$1.serial" | cat -v
	return 1
}
main() {
	ended $1 main 127 || return 1
	grep -v 'bytes free$' "$t/main-$1.serial" >"$t/have" || :
	diff "$t/want" "$t/have" || return 1
	echo "ok $1 main: $(($(grep -vc "^cache$\|^cd " "$t/cmds"))) programs give what they do in node"
	grep 'bytes free$' "$t/main-$1.serial" >"$t/counts"
	# How often it compiled, found & freed. The 2nd & 3rd have to be the same but for that, with nothing in use: else something leaks.
	# Then many are kept, till memory is short & modules nobody uses go. On Linux programs' memory isn't in the heap, so there they stay
	awk -v ranges=$([ $1 != linux ] || echo 1) '
		$11 != 0 { bad = 1 }
		NR == 1 { if ($1 != 11 || $3 != 14 || $5 != 6) bad = 1 }
		NR == 3 { if ($14 != left) bad = 1 }
		NR == 5 { if (ranges ? $5 != freed : $5 < freed + 50) bad = 1 }
		{ freed = $5; left = $14 }
		END { exit bad || NR != 5 }
	' "$t/counts" || { echo "$1 main: wrong counts"; cat "$t/counts"; return 1; }
	cat "$t/counts"
}
push() {
	ended $1 push 0 || return 1
	# all were right, some had to go, & all did when nothing used them
	awk 'NR == 1 { if ($0 != "ok") bad = 1; next } $11 != 0 { bad = 1 } NR == 2 { if ($5 < 1) bad = 1 } NR == 3 { if ($5 != $1) bad = 1 } END { exit bad || NR != 3 }' "$t/push-$1.serial" ||
		{ echo "$1 push:"; tail -n 20 "$t/push-$1.serial"; return 1; }
	echo "ok $1 push: all programs were right, & $(awk 'NR == 2 { print $5 }' "$t/push-$1.serial") pushed out"
}
# prog CPU PART
prog() {
	ended $1 $2 5 || return 1
	grep -v 'bytes free$' "$t/$2-$1.serial" >"$t/have" || :
	{
		[ $2 != prog ] || cat "$t"/slow.out/*
		# those of progs, then of again twice
		for f in $(awk -v m=$2 -v n=$(wc -l <"$t/progs") '
			m != "prog" && (NR > n ? NR - n : NR) % 4 != m { next }
			{ s = sprintf("%05d ", NR); if (NR > n) b = b s; else a = a s }
			END { print a b b }' "$t/shake"); do cat "$t/shake.out/$f"; done
	} >"$t/want.$2"
	diff "$t/want.$2" "$t/have" || return 1
	grep 'bytes free$' "$t/$2-$1.serial" >"$t/counts"
	# the second time leaves all as the first did, but for what compilers got
	# When cores are busy another may get a compiler in the second round: 2 MiB, & up to 16 bytes on each side that are too few to give back, see frames
	awk '$11 != 0 { bad = 1 } { has = $14 * 1048576 + $18 } NR == 2 { lost = left - has; if (lost < 0 || lost > ($14 - mib) * 16) bad = 1 } { left = has; mib = $14 } END { exit bad || NR != 2 }' "$t/counts" ||
		{ echo "$1 $2: something leaks"; cat "$t/counts"; return 1; }
	case $2 in prog) s= ;; *) s=" with shake" ;; esac
	echo "ok $1 prog$s: $(wc -l <"$t/have") lines are the same as from node"
}
bad=0
for a in $cpus; do
	if [ $a = wasm ] || [ $a = waxos ]; then :
	elif ended $a cache 0 && [ "$(cat "$t/cache-$a.serial")" = ok ]; then echo "ok $a cache in k0"; else bad=1; fi
	if [ $a = wasm ] || [ $a = waxos ]; then :
	elif ended $a grow 0 && [ "$(cat "$t/grow-$a.serial")" = ok ]; then echo "ok $a grow"; else tail -c 300 "$t/grow-$a.serial"; bad=1; fi
	push $a || bad=1
	main $a || bad=1
	for m in prog 0 1 2 3; do prog $a $m || bad=1; done
done
exit $bad
