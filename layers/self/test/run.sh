#!/bin/sh
# waxos builds layers itself: what it makes must be the same as what's made on Linux
#   layers/self/test/run.sh [LAYER ..]     on Linux. luwa lua posix-c-dev if none is given
set -e
cd "$(dirname "$0")/../../.."
[ $# -gt 0 ] || set -- luwa lua posix-c-dev
./build.sh "$@"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
st=0
./run.sh -l self -- sh /test/self.sh "$@" </dev/null >"$tmp/log" || st=$?
tr -d '\r' <"$tmp/log" | sed -n '/^== built$/,/^== end$/p' | sed '1d;$d' >"$tmp/waxos"
if [ $st != 0 ] || [ ! -s "$tmp/waxos" ]; then
	cat "$tmp/log"
	echo "waxos can't build $*: status $st"
	exit 1
fi
export LC_ALL=C
for l in "$@"; do
	(cd target/waxos/$l/root && find . -type f -exec cksum {} + | sed "s/^/$l /" | sort)
done >"$tmp/linux"
diff "$tmp/linux" "$tmp/waxos"
echo "waxos builds $*: same bytes, $(wc -l <"$tmp/linux") files"
