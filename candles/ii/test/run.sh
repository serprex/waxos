#!/bin/sh
# The ii candle talks to server.sh, both in one waxos
#   sh candles/ii/test/run.sh     after ./run.sh -n -l ii, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp candles/ii/test/serve.c candles/ii/test/server.sh "$tmp/"
CPU=${CPU:-linux} timeout 120 ./run.sh -q -l ii -r "$tmp" -- sh -ec '
	# until_ CMD ..: waits for it to be true, for 20 s at most
	until_() {
		n=0
		until "$@" 2>/dev/null; do
			n=$((n + 1))
			[ $n -lt 200 ] || { echo "waited for: $*"; cat log; exit 1; }
			sleep 0.1
		done
	}
	c17 -o serve serve.c
	./serve port sh server.sh 2>log &
	until_ test -s port
	ii -s localhost -p "$(cat port)" -n wax -f "Wax Wing" >ii.log 2>&1 &
	d=irc/localhost
	until_ grep -q Welcome $d/out
	echo "/j #birds" >$d/in
	until_ grep -q "<robin> hello wax" "$d/#birds/out"
	echo "hello robin" >"$d/#birds/in"
	until_ grep -q "<robin> psst" $d/robin/out
	grep -q "<wax> hello robin" "$d/#birds/out"
	echo "/q bye now" >$d/in
	wait $!
	until_ test -s served
	# it takes its fifos with it
	[ ! -e $d/in ]
	[ ! -e "$d/#birds/in" ]
'
echo ok
