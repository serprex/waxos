#!/bin/sh
# Runs a command in waxos on x86-64 Linux, in the top dir, with the posix layer's tools. What it changes there changes for real
#   ./boot/k1.sh CMD [ARG ..]
#   BUILD=node ./boot/k1.sh CMD ..      the same in node, with k1 as wasm
# All of it is built from source first, each time: the seed & k1 as run.sh does, then wash, the shell, from h0.wasm, & start.sh builds the rest.
# There's nothing to read on stdin
set -e
cd "$(dirname "$0")/.."
. boot/tape.sh
top=$(pwd -P)
mkdir -p out
t=$(mktemp -d "$top/out/k1.XXXXXX")
trap 'rm -rf "$t"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
case $BUILD in
node) cpu=wasm by=js ;;
*)
	cpu=linux by=x86
	seed_of x86 >"$t/seed"
	chmod +x "$t/seed" ;;
esac
kernel_in "$t/files"
mkdir -p "$t/files/bin" "$t/files/tmp" "$t/files/lib" "$t/files/etc/waxos"
{
	texts_of $cpu $by
	d=$(word "$top")
	cat <<EOF
real $d $d
cd $d
boot/h0.wasm <boot/h1.h0 >/bin/h1
h1 <boot/w0.h1 >/bin/w0
w0 <boot/wa.w0 >/bin/wa
wa layers/wash/user/wash.wa /bin/wash
EOF
	quoted wash boot/start.sh "$@"
	printf '\0'
	tar --format=ustar -cf - -C "$t/files" .
} >"$t/tape"
case $BUILD in
node) node boot/seed/js/node.js "$t/tape" ;;
*) "$t/seed" "$t/tape" ;;
esac
