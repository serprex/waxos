#!/bin/sh
# How fast os & k1 are: each call, pipes, make, booting, & how long k1jit takes to compile os
#   ./kernel/bench.sh [linux linux1 wasm x86 real]      from the top dir, all if none is given. linux1 has one core. real is Linux by itself, with musl
# Each runs alone, or they'd slow each other down. So does nothing else, best
set -e
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export LC_ALL=C
l=posix-c-dev
./boot/boot.sh "$PWD/boot/js/host.js" "$PWD/out/boot"
mkdir "$t/share"
cp kernel/bench.c "$t/share"
WAXBIN=$PWD/out/boot/bin boot/js/host.js wa layers/os/init.wa "$t/share/os.wasm"
chmod +x "$t/share/os.wasm"
# what runs in waxos. $1 is bench.c, as QEMU can't share a dir. $2 is where os.wasm is, if it's there
cat >"$t/in.sh" <<'E1'
mkdir -p /tmp/w && cd /tmp/w
printf '%s\n' "$1" >bench.c
c17 -o bench bench.c && ./bench
./bench start c17
# it can't run, as nothing gives it what it imports, but it's compiled first. What's compiled of a real file isn't kept, so it's copied
[ -z "$2" ] || { cp "$2/os.wasm" . && ./bench start ./os.wasm; }
i=0
while [ $i -lt 60 ]; do
	printf '#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\nint f%d(int x) { char b[99]; snprintf(b, sizeof b, "%%d", x); return atoi(b) + strlen(b); }\n' $i >f$i.c
	i=$((i + 1))
done
echo 'int main(void) { return 0; }' >main.c
printf '.POSIX:\nO = main.o %s\nall: $(O)\n\tc17 -o all $(O)\n.c.o:\n\tc17 -c $<\n' "$(i=0; while [ $i -lt 60 ]; do printf 'f%d.o ' $i; i=$((i + 1)); done)" >makefile
# make does one at a time, so sh does many
echo 'i=0; while [ $i -lt 60 ]; do c17 -c f$i.c & i=$((i + 1)); done; wait' >many
secs() { awk -v s="$1" '$1 == "real" { printf "%-28s %10.2f s\n", s, $2 }' t; }
/bin/time -p make 2>t >/dev/null || cat t
secs 'make, 61 files'
/bin/time -p sh many 2>t
secs '60 files at once'
E1
# ms CMD ..: the best of 5
ms() {
	b=
	for i in 1 2 3 4 5; do
		s=$(date +%s%N)
		"$@" >/dev/null 2>&1 </dev/null
		e=$((($(date +%s%N) - s) / 1000000))
		[ -n "$b" ] && [ $b -le $e ] || b=$e
	done
	printf '%-28s %10d ms\n' "boot, true, & the end" $b
}
for h in ${*:-linux linux1 wasm x86 real}; do
	echo "== $h"
	if [ $h = real ]; then
		(cd "$t" && musl-gcc -O2 -o bench share/bench.c && mkdir r && cd r && ../bench)
		continue
	fi
	(
		share="-r $t/share:/share" at=/share
		case $h in
		linux1) export CPU=linux CPUS=1 ;;
		x86) export CPU=x86; share= at= ;;
		*) export CPU=$h ;;
		esac
		./run.sh -n -l $l >/dev/null 2>&1
		ms ./run.sh -q -l $l -- true
		./run.sh -q -l $l $share -- sh -c "$(cat "$t/in.sh")" sh "$(cat kernel/bench.c)" $at </dev/null
	)
done
