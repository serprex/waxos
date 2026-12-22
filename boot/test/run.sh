#!/bin/sh
# Tests wa, wherever it runs: the .wa files here have to give the bytes in their .hex, & those in bad.txt their message.
#   sh boot/test/run.sh WA ..       WA .. being the command that runs wa
#   sh boot/test/run.sh -w WA ..    writes the .hex files, for when a change to what wa gives is meant
cd "$(dirname "$0")"
write=
[ "$1" = -w ] && write=1 && shift
tmp=${TMPDIR:-/tmp}/watest.$$
mkdir "$tmp"
trap 'rm -rf "$tmp"' EXIT
pass=0 failed=0
fail() { echo "FAIL $*"; failed=$((failed + 1)); }
for f in *.wa; do
	n=${f%.wa}
	"$@" "$f" >"$tmp/out" 2>"$tmp/err" || { fail "$f: $(cat "$tmp/err")"; continue; }
	od -An -v -tx1 "$tmp/out" >"$tmp/hex"
	[ -z "$write" ] || cp "$tmp/hex" "$n.hex"
	if cmp "$tmp/hex" "$n.hex"; then pass=$((pass + 1)); else fail "$f"; fi
done

# makes bad.txt into files 1.wa & on, each with what's expected in 1.want
awk -v dir="$tmp/" '
	/^= / { close(f ".wa"); f = dir (++n); print substr($0, 3) >(f ".want"); close(f ".want"); next }
	f { print >(f ".wa") }
' bad.txt
i=1
while [ -f "$tmp/$i.wa" ]; do
	want=$i.wa:$(cat "$tmp/$i.want")
	got=$(cd "$tmp" && "$@" "$i.wa" out2 2>&1 >/dev/null)
	st=$?
	if [ "$st" = 1 ] && [ "$got" = "$want" ] && [ ! -e "$tmp/out2" ]; then pass=$((pass + 1))
	else fail "bad.txt: want $want, got $got, status $st"; fi
	i=$((i + 1))
done
echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
