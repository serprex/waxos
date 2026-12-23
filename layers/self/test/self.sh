# Builds layers inside waxos, then prints LAYER CKSUM SIZE FILE for each file it made, sorted. run.sh compares them
#   sh /test/self.sh LAYER ..
cd /src/waxos && sh build.sh "$@" || exit
echo "== built"
for l in "$@"; do
	(cd target/waxos/$l/root && find . -type f -exec cksum {} + | sed "s/^/$l /" | sort)
done
echo "== end"
