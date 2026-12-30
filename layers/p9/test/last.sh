#!/bin/sh
# Tests that p9's files last in dirs that seed.sh makes: on a volume with QEMU, & in the computer's own with linux & wasm. The other tests run there too
#   ./layers/p9/test/last.sh [linux wasm x86 arm64 riscv ..]     from the top dir. The first 3 if none is given
set -e
export LC_ALL=C
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
bad() { echo "$*"; exit 1; }
one() {
	cpu=$1 d="$t/$1, dir" real=
	case $cpu in linux | wasm) real=real ;; esac
	run() { timeout 60 "$d/run.sh" "$@" </dev/null 2>&1 | tr -d '\r' | tail -n 1; }
	ok() {
		have=$(run "$@")
		[ "$have" = ok ] || bad "$cpu: $* said $have"
	}
	ok last-test 1 $real
	ok last-test 2 $real
	ok p9-test $real
	for i in ns mnt thread; do ok $i-test; done
	ok last-test 2 $real
	if [ "$real" ]; then
		k="$d/root/keep"
		[ "$(cat "$k/f") $(cat "$k/new") $(stat -c '%a %Y' "$k/new")" = "hello he 640 1000000000" ] || bad "$cpu: the host has other files"
		# what the host changes is seen, but for what Plan 9 has none of
		mkfifo "$k/gone"
		ok last-test 2 real
		rm "$k/gone"
		ln -s f "$k/gone"
		ok last-test 2 real
		printf hellx >"$k/f"
		have=$(run last-test 2 real)
		case $have in "0020 failed"*) ;; *) bad "$cpu: with another file it said $have" ;; esac
	else
		ok last-test big
		ok last-test check
		# a change is written after 5 s, also when nothing asks
		QEMUFLAGS="-pidfile $t/$cpu.pid" "$d/run.sh" last-test late </dev/null >"$t/$cpu.2" 2>&1 &
		n=0
		until grep -q ready "$t/$cpu.2" || [ $n = 300 ]; do sleep 0.1; n=$((n + 1)); done
		sleep 7
		kill -9 "$(cat "$t/$cpu.pid")"
		wait $! || :
		ok last-test more
	fi
	echo "ok p9's files last on $cpu"
}
# they build in the same place, so one after another
for cpu in ${*:-linux wasm x86}; do CPU=$cpu ./seed.sh -l p9/test "$t/$cpu, dir" >/dev/null; done
# a dir of the host's in one of ours
at() {
	mkdir -p "$t/a$1" "$t/b$1"
	got() { CPU=$1 timeout 60 ./run.sh -q -l p9/test -r "$t/a$1:/x/keep" -r "$t/b$1:$2" -- last-test $3 real </dev/null 2>&1 | tail -n 1; }
	have=$(got $1 /x/b 2)
	case $have in "0020 failed"*) ;; *) bad "$1: with an empty dir it said $have" ;; esac
	for i in "/bin 55" "/bin/p9-test/x 54" "/x/keep 10"; do
		have=$(got $1 ${i% *} 1)
		[ "$have" = "k1: real $t/b$1: error ${i#* }" ] || bad "$1: at ${i% *} it said $have"
	done
	echo "ok p9 with a dir of $1's"
}
all=
for cpu in ${*:-linux wasm x86}; do
	one $cpu &
	all="$all $!"
	case $cpu in linux | wasm) at $cpu & all="$all $!" ;; esac
done
st=0
for p in $all; do wait $p || st=1; done
exit $st
