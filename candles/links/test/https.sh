#!/bin/sh
# The links candle gets pages over https, & none whose certificate is bad. The certificates are made by this computer's openssl, & the servers
# are tls.c, in the same waxos. Last is example.com, which shows that Mozilla's list works, so this needs the network
#   sh candles/links/test/https.sh     after ./run.sh -n -l links, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
top=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp candles/links/test/next.html candles/links/test/tls.c "$tmp/"
mkdir "$tmp/lib"
tar -xf "$(ls -t out/candles/mbedtls-*.tar.gz | head -n 1)" -C "$tmp/lib"
cd "$tmp"
quiet() { "$@" >log 2>&1 || { cat log; exit 1; }; }
root() { quiet openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout "$1.key" -out "$1.pem" -subj "/C=XX/O=Birds/CN=$1" -addext "$2"; }
root ca basicConstraints=critical,CA:TRUE
root self subjectAltName=DNS:localhost,IP:127.0.0.1
# cert NAME SUBJECTALTNAME WHEN ..: one our root signs
cert() {
	n=$1
	echo "subjectAltName=$2" >"$n.ext"
	shift 2
	quiet openssl req -newkey rsa:2048 -nodes -keyout "$n.key" -out "$n.csr" -subj "/CN=$n"
	quiet openssl x509 -req -in "$n.csr" -CA ca.pem -CAkey ca.key -extfile "$n.ext" -out "$n.pem" "$@"
}
cert good DNS:localhost,IP:127.0.0.1 -days 30
cert other DNS:example.org,IP:127.0.0.2 -days 30
cert old DNS:localhost,IP:127.0.0.1 -not_before 20200101000000Z -not_after 20200201000000Z
cat >pages.sh <<'E'
c17 -D _XOPEN_SOURCE=800 -I lib/usr/include -o tls tls.c lib/usr/lib/libmbedtls.a
pem=/candles/links/root/etc/ssl/cert.pem
cp $pem mozilla.pem
cp ca.pem $pem
# page URL STATUS TEXT: the page there, or what's said instead, has TEXT. It waits for a server that's still starting
page() {
	for n in 1 2 3 4 5 6 7 8 9 10; do
		st=0
		timeout 20 links -dump "$1" >out 2>&1 || st=$?
		grep -q 'Connection refused' out || break
		sleep 0.5
	done
	[ $st = "$2" ] && grep -q "$3" out || { echo "$1: it ended with $st"; cat out; }
}
# serve NAME VERSION: one server at a time
serve() {
	[ -z "$s" ] || { kill $s; wait $s 2>/dev/null; }
	port=$((port + 1))
	./tls $port "$1" "$2" &
	s=$!
}
port=4430
serve good 3
page https://localhost:$port/ 0 'This is the next page'
page https://127.0.0.1:$port/ 0 'This is the next page'
serve good 2
page https://localhost:$port/ 0 'This is the next page'
for v in 2 3; do
	serve other $v
	page https://localhost:$port/ 1 'Invalid certificate'
	page https://127.0.0.1:$port/ 1 'Invalid certificate'
	serve old $v
	page https://localhost:$port/ 1 'Invalid certificate'
	serve self $v
	page https://localhost:$port/ 1 'Invalid certificate'
done
kill $s
cp mozilla.pem $pem
page https://example.com/ 0 'documentation examples'
E
cd "$top"
CPU=${CPU:-linux} timeout 100 ./run.sh -q -l links -r "$tmp" -- sh pages.sh </dev/null >"$tmp/said" 2>&1 || echo "it ended with $?" >>"$tmp/said"
cat "$tmp/said"
[ ! -s "$tmp/said" ]
echo ok
