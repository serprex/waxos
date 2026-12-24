# Goes on where k1.sh's tape ends: waxos has only wa & wash, & this source. Builds the other tools to /bin, then runs a command
#   wash boot/start.sh CMD [ARG ..]
set -e
ids=
make() {
	wa "$1" "$2" &
	ids="$ids $!"
}
for f in layers/wawk/user/*.wa layers/posix/user/*.wa; do
	n=${f##*/}
	make "$f" "/bin/${n%.wa}"
done
make layers/posix/plug/re.wa /lib/re.wasm
for i in $ids; do wait $i; done
cp /bin/wash /bin/sh
cp /bin/wawk /bin/awk
cp /bin/test "/bin/["
cp layers/posix/lib/*.awk /lib/
for f in layers/posix/user/* layers/self/user/*; do
	case $f in *.wa) ;; *) cp "$f" /bin/ ;; esac
done
chmod +x /bin/*
# what the next k1 is built with
sh kernel/ops/hex.sh /bin/waxrun /
sh boot/seed/k0.sh /bin/waxrun /
"$@"
