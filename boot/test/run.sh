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
# od's bytes, with a new line for each section & function, so a change to one doesn't move the rest in a diff
lines() {
	od -An -v -tx1 "$1" | awk '
		function digit(c) { return index("0123456789abcdef", c) - 1 }
		function leb(  v, m, x) {
			m = 1
			do {
				x = digit(substr(b[p], 1, 1)) * 16 + digit(substr(b[p], 2, 1))
				p++
				v += x % 128 * m
				m *= 128
			} while (x >= 128 && p < n)
			return v
		}
		{ for (i = 1; i <= NF; i++) b[n++] = $i }
		END {
			for (p = 8; p < n; p = end) {
				start[p] = ""
				id = b[p++]
				len = leb()
				end = p + len
				if (id != "0a") continue
				for (c = leb(); c > 0 && p < end; c--) {
					start[p] = " "
					len = leb()
					p += len
				}
			}
			for (i = 0; i < n; i++) {
				if (i in start) { indent = start[i]; col = 0; sep = "\n" indent }
				else if (col == 16) { col = 0; sep = "\n " indent }
				else sep = i ? " " : ""
				printf "%s%s", sep, b[i]
				col++
			}
			print ""
		}
	'
}
for f in *.wa; do
	n=${f%.wa}
	"$@" "$f" >"$tmp/out" 2>"$tmp/err" || { fail "$f: $(cat "$tmp/err")"; continue; }
	lines "$tmp/out" >"$tmp/hex"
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
	else fail "bad.txt: want $want, got $got, status $st"; rm -f "$tmp/out2"; fi
	i=$((i + 1))
done
echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
