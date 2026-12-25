#!/bin/sh
# The links candle prints pages, from files & over http, while keys are typed at another & a third is on the screen. It takes Linux, where script gives it a terminal
#   sh candles/links/test/run.sh     after ./run.sh -n -l links, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
dump= pty= g=
trap 'for p in $dump $pty $g; do kill $p 2>/dev/null || :; done; rm -rf "$tmp"' EXIT
mkdir "$tmp/dump" "$tmp/ui"
cp candles/links/test/* "$tmp/dump/"
cp candles/links/test/*.html "$tmp/ui/"
gzip "$tmp/dump/next.html"
export CPU=${CPU:-linux}
timeout 60 ./run.sh -q -l links -r "$tmp/dump" -- sh -ec '
	links -dump page.html | diff page.txt -
	if links -dump nosuch.html 2>/dev/null; then echo "it read a file that is not there"; exit 1; fi
	c17 -o serve serve.c
	./serve port sh answer.sh &
	n=0
	until [ -s port ]; do n=$((n + 1)); [ $n -lt 100 ]; sleep 0.1; done
	links -dump "http://127.0.0.1:$(cat port)/a?b=c" | grep -qx "   This is the next page."
	wait $!
	grep -qx "GET /a?b=c HTTP/1.1" asked
' </dev/null &
dump=$!

timeout 60 ./run.sh -q -l links -g "$tmp/page.ppm" -r "$tmp/ui" -- timeout 5 links -g pictures.html </dev/null >"$tmp/g" 2>&1 &
g=$!

# seen TEXT: waits till it's shown, for 10 s at most, then forgets all up to there
at=0
seen() {
	n=0
	until k=$(tail -c "+$((at + 1))" "$tmp/out" | grep -aobF -m 1 -e "$1"); do
		n=$((n + 1))
		[ $n -lt 100 ] || { echo "waited for: $1"; cat -v "$tmp/out"; exit 1; }
		sleep 0.1
	done
	at=$((at + ${k%%:*} + ${#1}))
}
type() { printf "$1" >&3; }
mkfifo "$tmp/keys"
: >"$tmp/out"
SHELL=/bin/sh timeout 60 script -qec "stty rows 24 cols 80; exec ./run.sh -q -l links -r '$tmp/ui' -- links page.html" /dev/null <"$tmp/keys" >"$tmp/out" 2>&1 &
pty=$!
exec 3>"$tmp/keys"
# it greets who starts it for the first time
seen 'Welcome to links!'
type '\r'
seen 'Birds & wax'
type '\r'
seen 'This is the next page.'
type z
seen 'Birds & wax'
type q
seen 'Do you really want to exit Links?'
type '\r'
exec 3>&-
wait $pty || { echo "it ended with $?"; exit 1; }
pty=
wait $dump
dump=
# timeout ends it. Its text is smooth, so there are many greys
wait $g || :
g=
[ "$(tail -c +16 "$tmp/page.ppm" | od -An -v -t x1 -w3 | sort -u | wc -l)" -gt 20 ] || { cat "$tmp/g"; echo "no picture of the page"; exit 1; }
for c in "fe 00 00" "00 00 fe"; do
	n=$(tail -c +16 "$tmp/page.ppm" | od -An -v -t x1 -w3 | grep -c "$c") || :
	[ "$n" = 256 ] || { echo "a JPEG of 16 by 16 pixels has $n of $c"; exit 1; }
done
echo ok
