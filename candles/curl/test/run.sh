#!/bin/sh
# Has wick build the recipe next to this, which is the test: its box has curl, but no network & none of this computer's files
#   sh candles/curl/test/run.sh     after ./run.sh -n -l curl, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
CPU=${CPU:-linux} timeout 120 ./run.sh -q -l curl -r . -- sh -ec '
	mkdir /tmp/made
	# what it is built with is here already. The test is not, so it always runs
	for x in curl libcurl mbedtls zlib; do cp out/candles/$x-[0-9]*.tar.gz /tmp/made/; done
	wick build -c candles -s out/src -o /tmp/made candles/curl/test
' </dev/null >/dev/null
echo ok
