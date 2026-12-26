# Builds layers inside waxos. What it makes has to be what's in /test/want
set -- $(ls /test/want)
ok 0 '' sh -c 'cd /src/waxos && sh build.sh "$@" >"$0" 2>&1 || { st=$?; tail "$0" >&2; exit $st; }' "$PWD/log" "$@"
for l in "$@"; do
	(cd /src/waxos/out/waxos/$l/root && sh /test/sums) >got
	ok 0 '' diff /test/want/$l got
done
