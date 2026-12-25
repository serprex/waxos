#!/bin/sh
# Has waxwing get sources from GitHub & sqlite.org, & build a candle from what it got. This needs the network
#   sh candles/fetch/test/run.sh     after ./run.sh -n -l fetch, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
CPU=${CPU:-linux} ./run.sh -q -l fetch -- sh -ec '
	bad() { echo "$*"; exit 1; }
	cd /tmp
	for n in lua sqlite; do
		. /src/candles/$n/candle.sh
		fetch $source >f
		[ "$(sha256 <f)" = "${source##* }" ] || bad "$n: it wrote another file"
	done
	# not with another sum, nor over http, nor when it is not there
	z=0000000000000000000000000000000000000000000000000000000000000000
	for u in https://www.sqlite.org/robots.txt http://www.sqlite.org/ https://www.sqlite.org/nosuch https://nosuch.invalid/; do
		if fetch "$u" $z >f 2>e; then bad "$u: it took that"; fi
		[ ! -s f ] || bad "$u: it wrote something"
		cat e
	done
	wick add "$(wick build lz4)"
	echo abc | lz4 -c | lz4 -dc
' </dev/null
echo ok
