#!/bin/sh
# Runs tests with a k1 that marks what ran, then writes out/cover/coverage.html: which of k1's code did, & which ways its branches went
#   ./cover/run.sh ./run.sh -l posix/test             any command from the top dir. CPU is linux
#   ./cover/run.sh ./kernel/test/test.sh linux        more tests add to it, as long as k1's source is the same
#   ./cover/run.sh                                    only writes it again
#   rm out/cover/marks                                 starts over
# COVER=1 has tapes with k1 built from main.wa here, by a wa that adds the marks: see boot/tape.sh & wa.wa. An ordinary k1 & wa have nothing of this.
# All else is built in out/ as always. ./run.sh -q with no command starts the k1 with marks after this, until the next build.
# What a build makes k1 do is in it too. In jit/ that is only what k1 compiled its compiler with, not what that compiles then.
# A k1 that's killed gives no marks
set -e
cd "$(dirname "$0")/.."
out=$PWD/out/cover
mkdir -p "$out"
sum_of() { cat kernel/*.wa kernel/linux/*.wa jit/*.wa jit/x86/*.wa os/*.wa boot/wa.w0 cover/*.wa | cksum; }
sum=$(sum_of)
if [ "$(cat "$out/sum" 2>/dev/null)" != "$sum" ]; then
	rm -f "$out/sum" "$out/marks"
	# what each mark is for
	./boot/k1.sh sh -c 'wa cover/wa.wa /tmp/wa && chmod +x /tmp/wa && /tmp/wa cover/main.wa /tmp/k1.wasm out/cover/lines'
	[ -s "$out/lines" ] || { echo "cover/run.sh: wa made no marks" >&2; exit 1; }
	echo "$sum" >"$out/sum"
fi
st=0
[ $# = 0 ] || COVER=1 CPU=linux "$@" 3>>"$out/marks" || st=$?
# marks are only for the source they were made from
if [ "$(sum_of)" != "$sum" ]; then rm -f "$out/marks"; echo "cover/run.sh: k1's source changed meanwhile" >&2; exit 1; fi
if [ ! -s "$out/marks" ]; then echo "cover/run.sh: no k1 left any marks" >&2; exit 1; fi
od -An -v -tu1 "$out/marks" | awk -f cover/report.awk -v html="$out/coverage.html" kernel/linux/ops.wa "$out/lines" -
exit $st
