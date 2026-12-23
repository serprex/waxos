#!/bin/sh
# Tests the compiler. Wants cargo, wasm-tools, & qemu-system-aarch64 & qemu-system-riscv64 for what isn't x86
#   sh jit/test.sh WAXHOST DIR [NAME ..]   from the top dir, DIR being a clone of https://github.com/WebAssembly/testsuite
# WAXBIN is where wa is, as for boot/test/run.sh. CPUS="x86 arm" tests only those. x86-nosimd is x86 with vector ops made of scalar ones
#   - the spec's tests, far.awk's & vectors.awk's, three ways: as is, with all that can move moved at ticks, & with the compiler compiled by itself
#   - modules with random damage: it has to refuse those interp does
#   - vectors.awk makes random funcs, whose results have to be what the interpreter gives. Seeds 1 to 100, or SEEDS="FROM TO"
#   - gc.awk does too, with structs, casts, exceptions & so on. Only for x86 yet, & with interp's runtime: compiled, moved, & some interpreted
set -e
host=$1
dir=$(cd "$2" && pwd)
shift 2
export WAXBIN="${WAXBIN:-target/boot/bin}"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
"$host" wa jit/spectest.wa "$t/spectest.wasm"
cargo build --release -q -p interp --features mix --example jit --example same
run=target/release/examples/jit
# jit.rs can't give or take a v128, so interp/test.sh has those for SIMD
[ $# -gt 0 ] || set -- $(cd "$dir" && ls *.wast | sed 's/\.wast$//' | grep -v '^simd_\|relaxed')
json='mkdir "$2/@" && wasm-tools json-from-wast --wasm-dir "$2/@" -o "$2/@/@.json" "$1/@.wast"'
printf '%s\n' "$@" | xargs -P 8 -I @ sh -c "$json" sh "$dir" "$t"
awk -f jit/far.awk >"$t/far.wast"
echo far | xargs -I @ sh -c "$json" sh "$t" "$t"
# where the others are, so they run in all three ways
mkdir "$t/vec"
seq ${SEEDS:-1 100} | xargs -P 8 -I @ sh -c 'awk -v seed=@ -f jit/vectors.awk >"$1/@.wat" && wasm-tools parse "$1/@.wat" -o "$1/@.wasm"' sh "$t/vec"
target/release/examples/same -w "$t"/vec/*.wasm
# not in a dir that's next to those, as jit.rs can't run them
mkdir -p "$t/gc/all"
seq ${SEEDS:-1 100} | xargs -P 8 -I @ sh -c 'awk -v seed=@ -f jit/gc.awk >"$1/@.wat" && wasm-tools parse "$1/@.wat" -o "$1/@.wasm"' sh "$t/gc/all"
cpus=${CPUS:-x86 x86-nosimd arm riscv}
flag() {
	case $1 in x86*) ;; *) echo "-c $1" ;; esac
}
# try CPU NAME ARGS..: what it says goes in NAME.out, & how it ended in NAME.st
try() {
	o=$t/out.$1
	cpu=$(flag $1)
	n=$2
	shift 2
	st=0
	"$run" $cpu "$@" >"$o/$n.out" 2>&1 || st=$?
	echo $st >"$o/$n.st"
}
# more of those with exceptions, refs with types & so on. Only for x86, as the others don't do most of it
new='/\(array\|struct\|br_on\|ref\|call_ref\|return_call\|throw\|try_table\|tag\|type\|extern\|i31\|local_init\|table_\)[^/]*/'
# each module by itself, as they take the longest. All CPUs share the processes, the slow ones going first
damaged() {
	{ echo "$t/spectest.wasm"; ls "$t"/*/*.0.wasm | awk 'NR % 12 == 0'; ls "$t"/vec/*.wasm | head -8; } >"$t/list"
	{ cat "$t/list"; ls "$t"/*/*.wasm | grep "$new" | awk 'NR % 6 == 0'; } | sort -u >"$t/list.x86"
	for c in $(printf '%s\n' $cpus | sed 's/^x86/~&/' | sort | tr -d '~'); do
		mkdir "$t/out.$c/damaged"
		l=$t/list
		case $c in x86*) l=$l.x86 ;; esac
		{ echo "$t/jit-$c.wasm"; cat "$l"; } | sed "s|^|$c |"
	done | xargs -P $(nproc) -L 1 sh -c 'run=$1 t=$2 c=$3 m=$4
		case $c in x86*) cpu= ;; *) cpu="-c $c" ;; esac
		o=$t/out.$c/damaged; n=$(basename "$m" .wasm); mkdir "$o/$n"
		st=0; TMPDIR="$o/$n" "$run" $cpu -s "$t/jit-$c.wasm" "$m" >"$o/$n.out" 2>&1 || st=$?; echo $st >"$o/$n.st"' sh "$run" "$t"
}
for c in $cpus; do
	mkdir "$t/out.$c"
	# next to spectest.wasm
	"$host" wa jit/jit-$c.wa "$t/jit-$c.wasm"
done
for c in $cpus; do
	try $c plain "$t/jit-$c.wasm" "$t"/*/*.json &
	try $c moved -h "$t/jit-$c.wasm" "$t"/*/*.json &
	try $c itself -s "$t/jit-$c.wasm" "$t"/*/*.json &
done
damaged
wait
objects() {
	st=0
	for a in "" -h "-m 1" "-m 2" "-h -m 3"; do
		ls "$t"/gc/all/*.wasm | xargs -P 8 -n 13 target/release/examples/same $a "$t/jit-$1.wasm" || st=1
	done >"$t/out.$1/objects.out" 2>&1
	echo $st >"$t/out.$1/objects.st"
}
for c in $cpus; do case $c in x86*) objects $c & ;; esac; done
wait
bad=0
for c in $cpus; do
	o=$t/out.$c
	cat "$o"/damaged/*.out >"$o/damaged.out"
	sort -rn "$o"/damaged/*.st | head -1 >"$o/damaged.st"
	for n in plain moved itself damaged objects; do
		[ -e "$o/$n.st" ] || continue
		echo "== $c, $n"
		if [ $n = damaged ]; then
			grep -v '^/' "$o/$n.out" | grep -v '^the compiler compiled itself' | head -20 || :
			awk '/^\//{for (i = 1; i < NF; i++) { if ($(i+1) == "agree,") a += $i; if ($(i+1) == "differ,") d += $i }} END {print a + 0 " agree, " d + 0 " differ"}' "$o/$n.out"
		elif [ $n = objects ]; then
			awk '/ calls, /{c += $1; d += $3; next} n++ < 20 {print} END {print c + 0 " calls, " d + 0 " differ"}' "$o/$n.out"
		else
			tail -20 "$o/$n.out"
		fi
		[ "$(cat "$o/$n.st")" = 0 ] || bad=1
	done
done
exit $bad
