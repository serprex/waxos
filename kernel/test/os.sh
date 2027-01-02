#!/bin/sh
# Tests how k1 & layers/os/init.wa share memory:
#   - an os that traps, or gives k1 an address it doesn't have, ends all with a message & 125. Each has its own tape, with layers/os/init.wa changed
#   - a CPU fault while a program runs ends all with 125, & k1 says what registers had. Only x86 & linux do that
#   - lists of parts to read & write, with an os whose memory grows as little as it can each time. As is, & with shake, which moves it
#   - an os that lacks an export k1 can't do without, or isn't there, ends all the same way. For one that only lacks others see layers/tinyos/test
#   ./kernel/test/os.sh [x86 linux wasm ..]     from the top dir
set -e
host=$PWD/boot/js/host.js out=$PWD/out/boot
. boot/tape.sh
./boot/boot.sh "$host" "$out"
export LC_ALL=C WAXBIN="$out/bin"
./kernel/ops/hex.sh "$host" "$out"
./boot/seed/k0.sh "$host" "$out"
t=$(mktemp -d "$PWD/out/ostest.XXXXXX")
trap 'rm -rf "$t"' EXIT
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
cpus=${*:-x86 linux wasm}
mkdir "$t/bin"
"$host" wa kernel/test/os.wa "$t/bin/os-test"

# what umask N does in the os of the first kind, & what k1 says of it
cat >"$t/bad.wa" <<'E1'
func bad_ n:i32
	local end_:i32
	memory.size 16 << =end_
	switch $s n
	case 1 end_ i32.load drop
	case 2 -4 0 i32.store
	case 3 unreachable
	case 4 1 0 end_ 1 host_in/4
	case 5 1 0 end_ 4 - 8 host_out/4
	case 6 1 0 16 -1 host_in/4
	case 7 1 -1 4 con_out/3
	case 8 end_ 1 random/2 drop
	case 9 RL_READ 0 end_ 2 - 4 0 0 0 i64.const 0 host_real/8 drop
	case 10 RL_STAT 0 end_ 8 - 0 0 0 0 i64.const 0 host_real/8 drop
	case 11 99 0 0 0 0 0 0 i64.const 0 host_real/8 drop
	case 12 NT_SEND 0 0 4 end_ 4 net_theirs/6 drop
	case 13 99 0 0 0 0 0 net_theirs/6 drop
	case 14 end_ 1 packet_put/2 drop
	case 15 end_ 1 packet_take/2 drop
	end
end
E1
cat >"$t/want" <<'E2'
1 k1: os: wasm trap: out of bounds memory access in call
2 k1: os: wasm trap: out of bounds memory access in call
3 k1: os: wasm trap: unreachable in call
4 k1: os: bad address in call
5 k1: os: bad address in call
6 k1: os: bad address in call
7 k1: os: bad address in call
8 k1: os: bad address in call
9 k1: os: bad address in call
10 k1: os: bad address in call
11 k1: os: bad address in call
12 k1: os: bad address in call
13 k1: os: bad address in call
14 k1: os: bad address in call
15 k1: os: bad address in call
lacks k1: os: it has no export in call
none k1: os: its source isn't in the tar in wa
nolayer k1: os: it failed in k1build
noos k1: os: it failed in k1build
E2
for k in bad small; do
	mkdir "$t/$k"
	cp -r kernel jit boot cover "$t/$k"
	mkdir "$t/$k/layers"
	cp -r layers/os layers/base "$t/$k/layers/"
	mv "$t/$k/layers/os/init.wa" "$t/init.wa"
	case $k in
	bad) awk -v f="$t/bad.wa" '
		/^# Does a call of process pid/ { while ((getline l <f) > 0) print l; n++ }
		{ print }
		/^func call:/ { c = 1 }
		c && /^\tos_enter/ { print "\top OP_UMASK == if a i32.load bad_/1 end"; c = 0; n++ }
		END { exit n != 2 }' "$t/init.wa" ;;
	small) awk '
		/^\tn 0x20000 \+ 16 >>u let want/ { sub(/0x20000/, "0x1001f"); n++ }
		/^\tpages 2 >>u want >u if/ { n++; next }
		{ print }
		END { exit n != 2 }' "$t/init.wa" ;;
	esac >"$t/$k/layers/os/init.wa"
done

sed '/^export call$/d' layers/os/init.wa >"$t/bad/layers/os/lacks.wa"
# layers of those names: with that os, with a source that isn't there, & with no os
mkdir "$t/bad/layers/lacks" "$t/bad/layers/none" "$t/bad/layers/noos"
echo 'os init.wa' | tee "$t/bad/layers/lacks/layer" >"$t/bad/layers/none/layer"
echo 'include "../os/lacks.wa"' >"$t/bad/layers/lacks/init.wa"
echo '# nothing' >"$t/bad/layers/noos/layer"

# tape CPU KIND COMMANDS [MAIN]: makes $t/KIND-CPU-NAME.tape
tape() {
	for f in boot/h0.h0 boot/h1.h0 boot/w0.h1; do cat $f; printf '\0'; done
	d=boot/seed/$1
	[ $1 != linux ] || d=boot/seed/x86
	[ $1 = wasm ] || { cat boot/seed/k0.w0 $d/k0.w0; printf '\0\0'; }
	wa_of $1
	printf '\0%s\0' ${4:-$(main_of $1)}
	case $3 in "os "*) ;; *) os_of ;; esac
	printf '%s\0' "$3"
	tar --format=ustar -cf - -C "$t/$2" kernel jit layers boot/wa.w0 boot/k1build.wa cover -C "$t" bin
}
# run CPU NAME: how it ended goes to NAME.st
run() {
	st=0
	set -- $1 "$t/$2"
	case $1 in
	x86) timeout 60 qemu-system-x86_64 $accel -smp 4 -m 256M -no-reboot -display none -monitor none -serial "file:$2.serial" -kernel "$t/seed-x86" -initrd "$2.tape" $QEMUFLAGS \
		-device isa-debug-exit,iobase=0xf4,iosize=1 || st=$?
		# QEMU says it so
		st=$((st / 2)) ;;
	arm64) timeout 100 qemu-system-aarch64 -M virt -cpu cortex-a72 -smp 4 -semihosting -m 256M -no-reboot -display none -monitor none -serial "file:$2.serial" -kernel "$t/seed-arm64" -initrd "$2.tape" $QEMUFLAGS || st=$? ;;
	riscv) timeout 100 qemu-system-riscv64 -M virt -bios none -m 256M -no-reboot -display none -monitor none -serial "file:$2.serial" -kernel "$t/seed-riscv" -initrd "$2.tape" $QEMUFLAGS || st=$? ;;
	linux) CPUS=4 timeout 60 "$t/seed-linux" "$2.tape" </dev/null >"$2.serial" 2>&1 || st=$? ;;
	wasm) MEMORY=256 timeout 60 boot/seed/js/node.js "$2.tape" </dev/null >"$2.serial" 2>&1 || st=$? ;;
	esac
	echo $st >"$2.st"
}
# waits till the program in FILE.serial counts
ready() {
	n=0
	until grep -q ready "$1.serial" 2>/dev/null || [ $n = 300 ]; do sleep 0.1; n=$((n + 1)); done
}
# fault CPU: as run, with one core. On Linux a signal that's never a trap of wasm's is the fault, & in QEMU an NMI
fault() {
	st=0
	f=$t/$1-fault
	case $1 in
	x86) { ready "$f"; echo nmi; } | timeout 60 qemu-system-x86_64 $accel -smp 1 -m 256M -no-reboot -display none -monitor stdio -serial "file:$f.serial" -kernel "$t/seed-x86" -initrd "$f.tape" $QEMUFLAGS \
		-device isa-debug-exit,iobase=0xf4,iosize=1 >/dev/null || st=$?
		st=$((st / 2)) ;;
	linux) CPUS=1 "$t/seed-linux" "$f.tape" </dev/null >"$f.serial" 2>&1 & p=$!
		ready "$f"
		kill -s ILL $p
		wait $p || st=$? ;;
	esac
	echo $st >"$f.st"
}
# regs CPU TEXT: whether TEXT is what a fault has k1 say. What registers had differs each time
regs() {
	case $1 in
	x86) names='cr2 r15 r14 r13 r12 r11 r10 r9 r8/rdi rsi rbp rbx rdx rcx rax/fault code rip rsp' ;;
	linux) names='r8 r9 r10 r11 r12 r13 r14 r15/rdi rsi rbp rbx rdx rax rcx rsp/rip code fault cr2' ;;
	esac
	want=$(echo "$names" | sed 's/[a-z0-9]*[a-z0-9]/& [0-9a-f]+/g; s,/, / ,g')
	echo "$2" | tr '\n' '/' | sed 's,/, / ,g' | tr -s ' ' | grep -Eq "^ready / / k1: CPU fault / $want / *$"
}
for a in $cpus; do
	d=boot/seed/$a
	[ $a != linux ] || d=boot/seed/x86
	[ $a = wasm ] || { "$host" h0 <$d/seed.h0 >"$t/seed-$a"; chmod +x "$t/seed-$a"; }
	while read -r n rest; do
		case $n in lacks | none | nolayer | noos) cmd="os $n" ;; *) cmd="/bin/os-test $n" ;; esac
		tape $a bad "$cmd" >"$t/$a-$n.tape"
	done <"$t/want"
	tape $a small "$(printf '/bin/os-test\n/bin/os-test\n')" >"$t/$a-small.tape"
	tape $a small "$(printf 'shake\n/bin/os-test\n')" $(shake_of $a) >"$t/$a-shake.tape"
	case $a in x86 | linux)
		tape $a small '/bin/os-test w' >"$t/$a-fault.tape"
		fault $a & ;;
	esac
	# 5 at a time
	n=0
	for i in small shake $(cut -d' ' -f1 "$t/want"); do
		run $a $a-$i &
		n=$((n + 1))
		[ $((n % 5)) != 0 ] || wait
	done
	wait
done
bad=0
for a in $cpus; do
	while read -r n want; do
		have=$(tr -d '\r' <"$t/$a-$n.serial" | tail -n 1)
		[ "$have" = "$want" ] && [ "$(cat "$t/$a-$n.st")" = 125 ] || { echo "$a: os-test $n ended with $(cat "$t/$a-$n.st"), & said: $have"; bad=1; }
	done <"$t/want"
	for i in small shake; do
		have=$(tr -d '\r' <"$t/$a-$i.serial" | tr '\n' ' ')
		[ $i = small ] && want="ok ok " || want="ok "
		[ "$have" = "$want" ] && [ "$(cat "$t/$a-$i.st")" = 0 ] || { echo "$a: $i ended with $(cat "$t/$a-$i.st"), & said: $have"; bad=1; }
	done
	case $a in x86 | linux)
		have=$(tr -d '\r' <"$t/$a-fault.serial")
		[ "$(cat "$t/$a-fault.st")" = 125 ] && regs $a "$have" || { echo "$a: a fault ended with $(cat "$t/$a-fault.st"), & said: $have"; bad=1; } ;;
	esac
	[ $bad = 1 ] || echo "ok $a os's memory"
done
exit $bad
