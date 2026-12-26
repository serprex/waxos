# has waxos build tools, & checks that it gives what this build did: the same bytes & modes
#   ./run.sh -l self/test                      what waxos on Linux built, against waxos in QEMU
#   BUILD=node ./run.sh -l self/test           the same, but built in node
# A candle that's in out/candles already isn't built again here, but in waxos it always is
needs=self
tools='luwa lua posix-c-dev'
init='sh /test/run.sh'
build() {
	cp layers/self/test/sums "$root/test/"
	mkdir "$root/test/want"
	for l in $tools; do (cd "$roots/$l/root" && sh "$root/test/sums" >"$root/test/want/$l"); done
}
