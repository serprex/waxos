# btget, which gets a file from BitTorrent peers when its Merkle root is known. wick gets candles with it
version=1
tools=waxwing
wants='net /etc/resolv.conf'
build() {
	wa sha256.wa sha256.o
	c17 -D _XOPEN_SOURCE=800 -o "$root/bin/btget" btget.c sha256.o
}
