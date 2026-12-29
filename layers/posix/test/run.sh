#!/bin/sh
# Runs layers' tests: each NAME.sh here tests one utility. It's the init of LAYER/test, see boot/k1build.wa
#   ./run.sh -l posix/test                                   all of the posix layer's, in waxos. CPU=linux & wasm do it too
#   ./run.sh -l posix/test -- sh /test/run.sh [-P N] [NAME ..]     only some
# N run at a time, 8 if not given. -P 1 runs them in turn
# One that takes over 5 minutes is ended, & has failed
# A test is a line like:
#   printf 'b\na\n' | ok 0 'a\nb\n' sort
# ok STATUS OUT CMD..: CMD's status is STATUS, its stdout is OUT (as printf takes it) & its stderr is empty.
# bad STATUS OUT CMD..: the same, but stderr must have something on it.
# With filt set, stdout goes through that command (run by the sh doing the tests) first,
# for output that differs between systems, like sizes & dates.
# The expected text is from the spec.
dir=$(cd "$(dirname "$0")" && pwd)
# run.sh -1 TMP NAME runs one test, in dirs of its own
one=
jobs=8
while getopts 1:P: o; do
	case $o in
	1) one=1 tmp=$OPTARG ;;
	P) jobs=$OPTARG ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))

check() {
	want_err=$1 want_st=$2 want=$3
	shift 3
	"$@" >out 2>err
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

if [ -n "$one" ]; then
	name=$1
	set --
	# pids start from 1 each time, so names with $$ in them need a dir of their own
	export TMPDIR="$tmp.d/$name"
	mkdir "$tmp/$name" "$TMPDIR" && cd "$tmp/$name" || exit 1
	# tests piped into run in a subshell, so the counts go in a file
	: >counts
	filt=
	. "$dir/$name.sh"
	cp counts "$tmp/$name.counts"
	exit 0
fi

tmp=${TMPDIR:-/tmp}/posixtest.$$
mkdir "$tmp" "$tmp.d" || exit 1
trap 'rm -rf "$tmp" "$tmp.d"' EXIT
[ $# = 0 ] && set -- $(cd "$dir" && ls *.sh | sed '/^run.sh$/d; /^check.sh$/d; s/\.sh$//')
list=
last=
for name in "$@"; do
	case $name in
	# mesg wants the terminal, & ps & time look at how much CPU time there was, so they run by themselves at the end
	mesg | ps | time) last="$last $name" ;;
	# it takes the longest
	kill) list="$name $list" ;;
	*) list="$list $name" ;;
	esac
done
if [ "$jobs" = 1 ]; then
	last="$list $last"
else
	printf '%s\n' $list | xargs -P "$jobs" -I @ sh -c 'timeout -k 10 300 sh "$1/run.sh" -1 "$2" "$3" >"$2/$3.log" 2>&1' sh "$dir" "$tmp" @
	for name in "$@"; do [ ! -e "$tmp/$name.log" ] || cat "$tmp/$name.log"; done
fi
for name in $last; do timeout -k 10 300 sh "$dir/run.sh" -1 "$tmp" "$name"; done
# one that didn't get to its end has failed too
for name in "$@"; do
	[ -e "$tmp/$name.counts" ] || { echo "FAIL $name: it didn't get to its end"; echo fail >"$tmp/$name.counts"; }
done
cat "$tmp"/*.counts >"$tmp/all"
pass=$(grep -c pass "$tmp/all")
failed=$(grep -c fail "$tmp/all")
echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
