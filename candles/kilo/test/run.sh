#!/bin/sh
# Types at the kilo candle, & looks at what it shows & saves. It takes Linux, where script gives it a terminal
#   sh candles/kilo/test/run.sh     after ./run.sh -n -l kilo, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
pty=
trap '[ -z "$pty" ] || kill $pty 2>/dev/null || :; rm -rf "$tmp"' EXIT
mkfifo "$tmp/keys"
esc=$(printf '\033')
# start FILE: opens it, with 12 rows & 40 columns
start() {
	: >"$tmp/out"
	SHELL=/bin/sh CPU=${CPU:-linux} timeout 60 script -qec "stty rows 12 cols 40; exec ./run.sh -q -l kilo -r '$tmp' -- kilo $1" /dev/null \
		<"$tmp/keys" >"$tmp/out" 2>&1 &
	pty=$!
	exec 3>"$tmp/keys"
	seen HELP:
}
# seen TEXT: waits till it's shown, for 10 s at most, then forgets what was shown up to now
seen() {
	n=0
	until tail -c "+$((at + 1))" "$tmp/out" | grep -aqF -e "$1"; do
		n=$((n + 1))
		[ $n -lt 100 ] || { echo "waited for: $1"; cat -v "$tmp/out"; exit 1; }
		sleep 0.1
	done
	at=$(wc -c <"$tmp/out")
}
type() { printf "$1" >&3; }
# ends: it quits, & with 0
ends() {
	exec 3>&-
	wait $pty || { echo "it ended with $?"; exit 1; }
	pty=
}

at=0
printf 'int a;\n\tb\nlast\n' >"$tmp/a.c"
start a.c
type x
# the size is the terminal's: the status line is 40 wide, in the row after 10 of text
seen "a.c - 3 lines (modified)             1/3"
type '\023'
seen 'bytes written'
[ "$(cat "$tmp/a.c")" = "$(printf 'xint a;\n\tb\nlast')" ]
# backspace, down, end of line by arrows, a new line, then find
type '\177\033[B\033[C\033[C!\rnew'
seen '4 lines'
type '\006las'
seen 'Search: las'
type '\r'
type '>'
type '\023'
seen 'bytes written'
printf 'int a;\n\tb!\nnew\n>last\n' | cmp - "$tmp/a.c"
# int is a type & has its color
grep -aqE "$esc\[[0-9]+mint" "$tmp/out"
type '\021'
ends

# one that isn't there. With changes ctrl+Q has to be typed 4 times
at=0
start new.txt
type 'hello\021'
seen 'unsaved changes'
[ ! -e "$tmp/new.txt" ]
type '\023'
seen 'bytes written'
[ "$(cat "$tmp/new.txt")" = hello ]
type '!\021\021\021\021'
ends
[ "$(cat "$tmp/new.txt")" = hello ]
echo ok
