#!/bin/sh
# Has waxos build layers in itself, & checks that it gives what the build here did: the same bytes & modes
#   ./boot/test/self.sh [x86 linux wasm ..]     from the top dir. x86 & linux if none is given
#   BUILD=node ./boot/test/self.sh ..           against what node built
set -e
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
# the checksum, size, & mode of each file
cat >"$t/sums" <<'E1'
export LC_ALL=C
{
	find . -type f -exec cksum {} +
	find . -exec ls -ld {} + | awk '{ print substr($1, 1, 10), $NF }'
} | sort
E1
layers='posix posix-c-dev'
./build.sh $layers
for l in $layers; do (cd "out/waxos/$l/root" && sh "$t/sums"); done >"$t/want"
bad=0
for cpu in ${*:-x86 linux}; do
	CPU=$cpu ./run.sh -n -l posix-c-dev
	CPU=$cpu ./run.sh -q -l posix-c-dev -- sh -c 'cd /src/waxos && sh build.sh $1 >/tmp/log 2>&1 || { cat /tmp/log; exit 1; }
		printf %s "$2" >/tmp/sums; for l in $1; do (cd out/waxos/$l/root && sh /tmp/sums); done' sh "$layers" "$(cat "$t/sums")" </dev/null | tr -d '\r' >"$t/have" || :
	if cmp -s "$t/want" "$t/have"; then echo "ok $cpu builds layers"; else echo "$cpu builds them another way:"; diff "$t/want" "$t/have" | head -20; bad=1; fi
done
exit $bad
