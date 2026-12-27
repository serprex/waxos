# btget gets a file from serve.c, on this waxos's own 127.0.0.1
tools="$tools posix-c-dev" source= wants=net
build() {
	bad() { echo "$*"; cat log; exit 1; }
	hash=000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
	magnet=magnet:?xt=urn:btmh:1220$hash
	c17 -D _XOPEN_SOURCE=800 -o serve serve.c
	# 2 pieces, & 71 blocks with a short one at the end. The other has a byte that's not the same
	awk 'BEGIN { while (n++ < 180000) print n }' >file
	{ dd if=file bs=1000 count=1000; echo x; dd if=file bs=1 skip=1000002 count=8; dd if=file bs=1000010 skip=1; } >broken 2>/dev/null
	size=$(($(wc -c <file)))
	[ "$size" = "$(($(wc -c <broken)))" ] || bad "broken isn't as long"
	root=42e18554009ec64c782c5f3b6b95583662dd2170de7c815d7d7649d6f9945477
	./serve file broken >log 2>&1 &
	until grep -q ready log 2>/dev/null; do sleep 0.1; done
	# by DHT, where the first peers have nothing & a bad file
	btget -d 127.0.0.1:7000 -l 127.0.0.1:7009 "$magnet&dn=file" $size $root >f 2>e || bad "$(cat e)"
	cmp file f
	grep -q 'bad file' e || bad "it didn't ask the peer with the bad file"
	# from a peer the magnet has
	btget -d 127.0.0.1:7009 -l 127.0.0.1:7009 "$magnet&x.pe=127.0.0.1:7003" $size $root >f || bad "not with x.pe"
	cmp file f
	# from one on the local network, which connects to it
	btget -d 127.0.0.1:7009 -l 127.0.0.1:7005 "$magnet" $size $root >f || bad "not from the local network"
	cmp file f
	kill %1
	# what can't be
	for x in "$magnet" "$magnet 0 $root" "$magnet $size 12" "magnet:?xt=urn:btih:$hash $size $root" "${magnet}x $size $root"; do
		s=0
		btget $x >f 2>e || s=$?
		[ $s = 2 ] && [ ! -s f ] || bad "$x: it took that"
	done
}
