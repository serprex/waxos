#!/bin/sh
# Tests the compiler. Needs node, wasm-tools, & qemu-system-aarch64 & qemu-system-riscv64 for what isn't x86
#   ./jit/test/test.sh DIR [NAME ..]     from the top dir, DIR being a clone of https://github.com/WebAssembly/testsuite. NAME .. are some of its files
# CPUS="x86 arm64" tests only those. x86 is k1 as a program on Linux, & x86-nosimd that with vector ops made of scalar ones.
# wasm runs in node by wasm.js, not in k1
#   - modules with random damage: it has to refuse those V8 does
#   - the rest runs in k1, as is & with all that can move moved at ticks & whenever a program asks for something, see spec-test.wa:
#     - the spec's tests, far.awk's, tables.awk's, segments.awk's, & those of exceptions.wast, modules.wast & results.wast
#     - random funcs, which have to do what they do in V8: vectors.awk's, atomics.awk's, gc.awk's with structs, casts, exceptions & so on, & arrays.awk's.
#       Seeds 1 to 100, or SEEDS="FROM TO"
#     - the compiler for each CPU, by which it has compiled itself. The code it makes has to be the same as when V8 runs it
set -e
. boot/tape.sh
# part CPU HOW K N: the Kth of N parts of the runs, or a compiler when K is code-NAME. The kernel takes up to 64 KB of commands
part() {
	case $1 in x86) k=linux s=linux b=x86 ;; x86-nosimd) k=linux-nosimd s=linux b=x86 ;; *) k=$1 s=$1 b=$1 ;; esac
	n=$t/$1.$2.$3
	{
		if [ $2 = plain ]; then main=$(main_of $k); else main=$(shake_of $k); fi
		texts_of $k $b src/waxos/$main
		os_of
		echo "cd /"
		# some throw or make objects so often that it takes too long to move all each time
		# a run for a trap repeats calls that the script's first run moved all in, so QEMU does those with fewer moves
		case $3 in
		code-*)
			[ $2 = plain ] || echo shake
			echo "/$3 $3.list"
			;;
		*)
			awk -v k=$3 -v n=$4 -v how=$2 -v s=$s 'NR % n == k {
			if (how != "plain") print "shake", $1 ~ /^(arrays-|gc-|exceptions)/ ? 47 : $2 && s != "linux" ? 8 : 1
			print "/spec-test", $1, $2 }' "$t/runs"
			;;
		esac
		printf '\0'
		cat "$t/files.tar"
	} >"$n.tape"
	seed_of $b >"$n.seed"
	chmod +x "$n.seed"
	set -- $s -m 512M -no-reboot -display none -monitor none -serial "file:$n.said" -kernel "$n.seed" -initrd "$n.tape"
	st=0
	case $1 in
	linux) CPUS=1 timeout 300 "$n.seed" "$n.tape" </dev/null >"$n.said" 2>&1 || st=$? ;;
	arm64) shift; timeout 300 qemu-system-aarch64 -M virt -cpu cortex-a72 -semihosting "$@" || st=$? ;;
	riscv) shift; timeout 300 qemu-system-riscv64 -M virt -bios none "$@" || st=$? ;;
	esac
	rm "$n.tape" "$n.seed"
	# what it ends with otherwise is the last command's
	[ $st != 124 ]
}
# xargs has this script do each part, as below
if [ "$1" = part ]; then
	shift
	part "$@" || echo "$1 $2 $3: it took too long" >>"$t/ends"
	exit
fi

dir=$(cd "$1" && pwd)
shift
host=$PWD/boot/js/host.js out=$PWD/out/boot
export WAXBIN="$out/bin" LC_ALL=C
cpus=${CPUS:-x86 x86-nosimd arm64 riscv wasm}
./boot/boot.sh "$host" "$out"
./kernel/ops/hex.sh "$host" "$out"
./boot/seed/k0.sh "$host" "$out"
t=$(mktemp -d "${TMPDIR:-/tmp}/jit.XXXXXX")
[ -n "$KEEP" ] || trap 'rm -rf "$t"' EXIT
mkdir "$t/json" "$t/vectors" "$t/gc" "$t/arrays" "$t/atomics" "$t/src"

# what to test
[ $# -gt 0 ] || set -- $(cd "$dir" && ls *.wast | sed 's/\.wast$//')
json='mkdir "$2/@" && wasm-tools json-from-wast --wasm-dir "$2/@" -o "$2/@/@.json" "$1/@.wast"'
printf '%s\n' "$@" | xargs -P 8 -I @ sh -c "$json" sh "$dir" "$t/json"
awk -f jit/test/far.awk >"$t/far.wast"
awk -f jit/test/tables.awk >"$t/tables.wast"
awk -f jit/test/segments.awk >"$t/segments.wast"
cp jit/test/exceptions.wast jit/test/modules.wast jit/test/results.wast "$t"
printf '%s\n' far tables segments exceptions modules results | xargs -I @ sh -c "$json" sh "$t" "$t/json"
for k in "vectors wasm" "vectors plain -vplain=1" "gc wasm" "atomics wasm" "atomics memories.wasm -vmems=1" "atomics big.wasm -vmems=1 -vbig=1"; do
	seq ${SEEDS:-1 100} | xargs -P 8 -I @ sh -c 'set -- "$1" $2; awk -v seed=@ $4 $5 -f jit/test/$2.awk >"$1/$2/@.$3.wat" && wasm-tools parse "$1/$2/@.$3.wat" -o "$1/$2/@.$3"' sh "$t" "$k"
done
awk -f jit/test/arrays.awk >"$t/all.wat"
wasm-tools parse "$t/all.wat" -o "$t/arrays/all.wasm"
# the spec's for atomics & shared memory. The other files there are older than those above
for n in atomic exports; do
	[ ! -e "$dir/proposals/threads/$n.wast" ] || cp "$dir/proposals/threads/$n.wast" "$t/threads-$n.wast"
done
for f in "$t"/threads-*.wast; do
	[ ! -e "$f" ] || basename "$f" .wast
done | xargs -I @ sh -c "$json" sh "$t" "$t/json"
node jit/test/spec.js make "$t" "$t"/json/*/*.json "$t"/*/*.wasm
"$host" wa jit/test/spec-test.wa "$t/s/spec-test"
"$host" wa jit/test/spectest-memory.wa "$t/s/spectest.wasm"

# the compilers, for node & as programs
compilers="x86 x86-nosimd arm64 riscv wasm"
for c in $compilers; do
	src=$PWD/jit/$c/main.wa
	[ -e "$src" ] || src=$PWD/jit/test/$c.wa
	"$host" wa "$src" "$t/jit-$c.wasm"
	printf 'include "%s"\n' "$src" "$PWD/jit/test/code.wa" >"$t/code.wa"
	"$host" wa "$t/code.wa" "$t/s/code-$c"
	# itself, & each 8th module
	cp "$t/jit-$c.wasm" "$t/s"
done
"$host" wa jit/wasm/engine.wa "$t/jit-engine.wasm"
(
	cd "$t/s"
	for c in $compilers; do
		{ ls jit-*.wasm; ls *.wasm | awk 'NR % 8 == 0'; } | sort -u | xargs node "$OLDPWD/jit/test/compile.js" code "$t/jit-$c.wasm" >"$t/code-$c.want"
		cut -d ' ' -f 1 "$t/code-$c.want" >"code-$c.list"
	done
)

# with vector ops made of scalar ones
kernel_in "$t/src"
mkdir "$t/src/src/waxos/kernel/linux-nosimd"
printf 'const NOSIMD=1\ninclude "../linux/main.wa"\n' >"$t/src/src/waxos/kernel/linux-nosimd/main.wa"
printf 'const SHAKE=1\ninclude "../linux-nosimd/main.wa"\n' >"$t/src/src/waxos/kernel/shake/linux-nosimd.wa"
tar --format=ustar -cf "$t/files.tar" -C "$t/src" src -C "$t/s" .

# damaged NAME: many copies of some modules, more of those with exceptions, refs with types & so on
damaged() {
	new='/\(array\|struct\|br_on\|ref\|call_ref\|return_call\|throw\|try_table\|tag\|type\|extern\|i31\|local_init\|table_\)[^/]*/'
	{
		echo "$t/s/spectest.wasm"
		ls "$t"/json/*/*.0.wasm | awk 'NR % 12 == 0'
		ls "$t"/vectors/*.wasm | head -8
		ls "$t"/atomics/*.wasm | head -8
		ls "$t"/json/*/*.wasm | grep "$new" | awk 'NR % 6 == 0'
	} | sort -u >"$t/$1.list"
	st=0
	xargs -P $((${P:-$(nproc)} / 4 + 1)) -n 4 node jit/test/compile.js damage "$t/jit-$1.wasm" ${DAMAGE:-3000000} <"$t/$1.list" >"$t/$1.damaged" 2>&1 || st=$?
	echo $st >"$t/$1.st"
}
for c in $compilers; do damaged $c & done
wait
bad=0
for c in $compilers; do
	echo "== compiler for $c, damaged modules"
	awk '/ agree, /{ a += $1; f += $3; l += $7; u += $13; d += $17; next } n++ < 20 { print }
		END { print a " agree, " f " of them fine, " l " only V8 sees another way, " u " not done yet, " d " differ" }' "$t/$c.damaged"
	[ "$(cat "$t/$c.st")" = 0 ] || bad=1
done

# in_node HOW WHAT N FILE ..: wasm.js does WHAT with each N files. moved leaves as often as it can, & pieces has a piece for each func. Says what's
# wrong & how many there were of each kind
in_node() {
	ticks= piece=
	case $1 in moved) ticks=1 ;; pieces) piece=1 ;; esac
	what=$2 n=$3
	shift 3
	st=0
	printf '%s\n' "$@" | HEAP=1500 TICKS=$ticks PIECE=$piece xargs -P $((${P:-$(nproc)} / 4 + 1)) -n $n node jit/test/wasm.js $what "$t/jit-engine.wasm" >"$t/node" 2>&1 || st=1
	awk '/^[0-9]+ (ok|same), /{ n = split($0, a, ", "); for (i = 1; i <= n; i++) { k = v = a[i]; sub(/^[0-9]+ /, "", k); if (!(k in all)) name[++names] = k; all[k] += v }; next }
		bad++ < 20 { print }
		END { for (i = 1; i <= names; i++) printf "%s%d %s", (i > 1 ? ", " : ""), all[name[i]], name[i]; print "" }' "$t/node"
	return $st
}
case " $cpus " in *" wasm "*)
	for how in plain moved pieces; do
		echo "== wasm, $how"
		in_node $how spec 30 "$t"/json/*/*.json || bad=1
		in_node $how same 20 "$t"/vectors/*.wasm "$t"/gc/*.wasm "$t"/atomics/*.wasm "$t"/arrays/*.wasm || bad=1
	done ;;
esac
cpus=$(for c in $cpus; do [ $c = wasm ] || echo $c; done)
[ -n "$cpus" ] || exit $bad

# the slow CPUs have more parts, which go first
for c in $cpus; do
	case $c in x86*) n=1000 ;; *) n=450 ;; esac
	n=$(($(wc -l <"$t/runs") / n + 1))
	for how in moved plain; do
		for k in $compilers; do echo "$n $c $how code-$k $n"; done
		for k in $(seq 0 $((n - 1))); do echo "$n $c $how $k $n"; done
	done
done | sort -srn | cut -d ' ' -f 2- >"$t/parts"
export t compilers
xargs -P ${P:-$(nproc)} -L 1 "$0" part <"$t/parts"
for c in $cpus; do for how in plain moved; do
	echo "== $c, $how"
	node jit/test/spec.js check "$t" "$t/$c.$how".[0-9]*.said || bad=1
	for k in $compilers; do cat "$t/code-$k.want"; done >"$t/want"
	for k in $compilers; do cat "$t/$c.$how.code-$k.said"; done | diff "$t/want" - >"$t/diff" && echo "$(wc -l <"$t/want") modules compiled the same by itself" ||
		{ bad=1; head -5 "$t/diff"; }
done; done
[ ! -s "$t/ends" ] || cat "$t/ends"
exit $bad
