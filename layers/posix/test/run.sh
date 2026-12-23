#!/bin/sh
# Runs the posix layer's tests: each NAME.sh here tests one utility.
#   layers/posix/test/run.sh [NAME ..]     on Linux, after ./run.sh -l posix -n
#   sh /test/run.sh [NAME ..]              in waxos: ./run.sh -- sh /test/run.sh
# On Linux, with LAYER set, those of another layer that needs posix, as LAYER=posix-c-dev
# A test is a line like:
#   printf 'b\na\n' | ok 0 'a\nb\n' sort
# ok STATUS OUT CMD..: CMD's status is STATUS, its stdout is OUT (as printf takes it) & its stderr is empty.
# bad STATUS OUT CMD..: the same, but stderr must have something on it.
# With filt set, stdout goes through that command (run by the sh doing the tests) first,
# for output that differs between systems, like sizes & dates.
# The expected text is from the spec, not from what GNU or BSD tools do.
dir=$(cd "$(dirname "$0")" && pwd)
# only waxos has this dir
if [ -d /etc/waxos ]; then
	x() { "$@"; }
else
	top=$(cd "$dir/../../.." && pwd)
	root=$top/target/waxos/${LAYER:=posix}/root
	dir=$top/layers/$LAYER/test
	# where c17 looks for its headers & libraries
	export C17ROOT=$root
	export WAXBIN=$root/bin WAXLIB=$root/lib
	# sh finds commands in PATH, & waxhost takes /bin to be WAXBIN
	x() { PATH=/bin "$top/target/x86_64-unknown-linux-musl/release/waxhost" "$@"; }
fi
tmp=${TMPDIR:-/tmp}/posixtest.$$
# in waxhost pids start from 1, so names with $$ in them need a dir of their own
export TMPDIR=$tmp.d
mkdir -p "$tmp" "$TMPDIR"
trap 'rm -rf "$tmp" "$tmp.d"' EXIT
cd "$tmp" || exit 1
# tests piped into run in a subshell, so the counts go in a file
: >counts

check() {
	want_err=$1 want_st=$2 want=$3
	shift 3
	x "$@" >out 2>err
	st=$?
	if [ -n "$filt" ]; then eval "$filt" <out >out2; mv out2 out; fi
	printf -- "$want" >want
	why=
	[ "$st" = "$want_st" ] || why="status $st, not $want_st"
	cmp -s out want || why="$why${why:+, }stdout differs"
	if [ "$want_err" = 1 ]; then [ -s err ] || why="$why${why:+, }no stderr"
	else [ -s err ] && why="$why${why:+, }stderr: $(head -n 1 err)"; fi
	if [ -z "$why" ]; then
		echo pass >>counts
	else
		echo fail >>counts
		echo "FAIL $name: $*: $why"
		if ! cmp -s out want; then
			echo "  want: $(od -c want | sed -n '1,4p' | tr -s " ")"
			echo "  got:  $(od -c out | sed -n '1,4p' | tr -s " ")"
		fi
	fi
}
ok() { check 0 "$@"; }
bad() { check 1 "$@"; }

[ $# = 0 ] && set -- $(cd "$dir" && ls *.sh | sed '/^run.sh$/d; /^check.sh$/d; s/\.sh$//')
for name in "$@"; do
	filt=
	. "$dir/$name.sh"
done
pass=$(grep -c pass counts)
failed=$(grep -c fail counts)
echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
