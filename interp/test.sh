#!/bin/sh
# Runs the wasm spec's tests on the interpreter, & those in interp/test. Wants wasm-tools
#   sh interp/test.sh DIR [NAME ..]    DIR being a clone of https://github.com/WebAssembly/testsuite
# They run several ways: some funcs on a second copy of the interpreter, as compiled code would be, & with all that can move moving.
# With JIT=FILE, what jit/jit-x86.wa assembles to, also with that compiling what it can, & some or all of it running
# With CPU=arm or CPU=riscv too, JIT is for that CPU, & only what it compiles is tested, in QEMU
set -e
dir=$(cd "$1" && pwd)
shift
[ -z "$JIT" ] || JIT=$(realpath "$JIT")
cd "$(dirname "$0")/.."
cargo build --release -q -p interp --features mix --example spec
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
[ $# -gt 0 ] || set -- $(cd "$dir" && ls *.wast | sed 's/\.wast$//')
json='mkdir "$2/@" && wasm-tools json-from-wast --wasm-dir "$2/@" -o "$2/@/@.json" "$1/@.wast"'
printf '%s\n' "$@" | xargs -P 8 -I @ sh -c "$json" sh "$dir" "$tmp"
printf '%s\n' mixed exceptions | xargs -I @ sh -c "$json" sh interp/test "$tmp"
# the args of each run, see examples/spec.rs
{
	[ -n "$CPU" ] || printf '%s\n' '' '-m 1' '-m 2' '-h' '-h -m 3'
	j="${CPU:+-c $CPU }-j $JIT"
	[ -z "$JIT" ] || printf '%s\n' "$j" "-s $j" "$j -m 1" "$j -m 2" "-h $j" "-h $j -m 3"
} >"$tmp/runs"
# each run is done in parts, several at a time
parts=8
ls "$tmp"/*/*.json | awk -v t="$tmp" -v n=$parts '{print >(t "/part." NR % n)}'
runs=$(wc -l <"$tmp/runs")
for n in $(seq "$runs"); do
	for p in "$tmp"/part.*; do echo "$n ${p##*.}"; done
done | xargs -P 8 -L 1 sh -c 'a=$(sed -n "$1p" "$0/runs")
	st=0; target/release/examples/spec $a $(cat "$0/part.$2") >"$0/$1.$2.out" 2>&1 || st=$?
	[ $st = 0 ] || echo "it ended with $st" >>"$0/$1.$2.out"; echo $st >"$0/$1.$2.st"' "$tmp"
for n in $(seq "$runs"); do
	echo "== spec $(sed -n "$n"p "$tmp/runs")"
	cat "$tmp/$n".*.out | awk '/^[0-9]+ passed, /{good += $1; bad += $3; next} / modules compiled$/{done += $1; of += $3; next}
		/^went |^the compiler compiled itself/{next} {print}
		END{if (of) print done " of " of " modules compiled"; print good + 0 " passed, " bad + 0 " failed"}' | tail -40
done
[ "$(cat "$tmp"/*.st | sort -rn | head -1)" = 0 ]
