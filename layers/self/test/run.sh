#!/bin/sh
# waxos builds layers, in node, in QEMU & as a program on Linux: what it makes must be the same
#   layers/self/test/run.sh [LAYER ..]     on Linux. luwa lua posix-c-dev if none is given
set -e
cd "$(dirname "$0")/../../.."
[ $# -gt 0 ] || set -- luwa lua posix-c-dev
export LC_ALL=C
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# as self.sh does
sums() {
	for l in "$@"; do
		(cd out/waxos/$l/root && find . -type f -exec cksum {} + | sed "s/^/$l /" | sort)
	done
}
# only for what is built on Linux
modes() { for l in "$@"; do (cd out/waxos/$l/root && find . ! -type l -exec stat -c '%a %n' {} + | sort); done; }
# else the second build would only take what the first one made
forget() { for l in "$@"; do rm -f "out/candles/$l"-*.tar.gz; done; }
forget "$@"
BUILD=node ./build.sh "$@"
sums "$@" >"$tmp/node"
modes "$@" >"$tmp/node.modes"
for l in "$@"; do rm -rf "out/waxos/$l/root"; done
forget "$@"
./build.sh "$@"
sums "$@" >"$tmp/linux"
modes "$@" >"$tmp/linux.modes"
diff "$tmp/node" "$tmp/linux"
diff "$tmp/node.modes" "$tmp/linux.modes"
st=0
./run.sh -l self -- sh /test/self.sh "$@" </dev/null >"$tmp/log" || st=$?
tr -d '\r' <"$tmp/log" | sed -n '/^== built$/,/^== end$/p' | sed '1d;$d' >"$tmp/qemu"
if [ $st != 0 ] || [ ! -s "$tmp/qemu" ]; then
	cat "$tmp/log"
	echo "waxos can't build $*: status $st"
	exit 1
fi
diff "$tmp/node" "$tmp/qemu"
echo "waxos builds $*: same bytes, $(wc -l <"$tmp/node") files"
