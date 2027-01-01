#!/bin/sh
# Runs k1 on Linux with a tape that has the profile command, & says on stderr which funcs took the CPU's time, k1's & the programs',
# which the kernel sees as hot, in that order, then how often compiled code stopped, & what for. Without perf it's only that
#   ./kernel/linux/prof.sh HOST OUT SEED TAPE      from the top dir, OUT being boot.sh's. ./run.sh -p does this
#   TOP=50 ..     how many funcs, 40 if not set
# Only time in user space is seen, not Linux's. For k1's names it needs wasm-tools
set -e
host=$1 out=$2 seed=$3 tape=$4
export LC_ALL=C
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
: >"$t/names"
if command -v wasm-tools >/dev/null; then
	WAXBIN=$out/bin "$host" wa kernel/profile/linux.wa "$t/k1"
	# imported funcs come first in the text too
	wasm-tools print "$t/k1" | awk '/^  \((import .*\()?func / { sub(/.*\(func /, ""); sub(/^\$/, ""); sub(/[ )].*/, ""); print n++, $0 }' >"$t/names"
fi
st=0
if perf record -q -e cycles:u -o "$t/try" true >/dev/null 2>&1; then
	perf record -q -k mono -e cycles:u -F 5000 -o "$t/data" "$seed" "$tape" 3>"$t/map" || st=$?
	# TIME: IP, the time in s with 9 digits after the point
	perf script -i "$t/data" --ns -F time,ip 2>/dev/null | awk '{ sub(/:$/, "", $1); sub(/\./, "", $1); print $1, "s", $2 }' >"$t/samples"
else
	echo "prof.sh: perf can't be used here, so there are only counts" >&2
	"$seed" "$tape" 3>"$t/map" || st=$?
	: >"$t/samples"
fi
grep '^count ' "$t/map" >"$t/counts" || :
grep -v '^count ' "$t/map" >"$t/code" || :
{
	sort -s -n -k 1,1 "$t/code" "$t/samples" | awk '
	# the names are read first
	FILENAME != "-" { names[$1] = $2; next }
	function hex(s,  i, v) {
		for (i = 1; i <= length(s); i++) v = v * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1
		return v
	}
	# the last of a[lo..hi] that is no more than v
	function last(a, lo, hi, v,  k) {
		while (lo < hi) {
			k = int((lo + hi + 1) / 2)
			if (a[k] <= v) lo = k; else hi = k - 1
		}
		return lo
	}
	function who(ip,  i) {
		for (i = nm; i; i--) if (ip >= at[i] && ip < end[i]) return fname[last(faddr, first[i], i == nm ? nf : first[i + 1] - 1, ip)]
		if (ip < kaddr[1] || ip > kaddr[nk] + 65536) return "other"
		return kname[last(kaddr, 1, nk, ip)]
	}
	$2 == "k" { kaddr[++nk] = $3; kname[nk] = "k1:" ($4 in names ? names[$4] : $4) }
	# before its first func is what all of its funcs use
	$2 == "m" { at[++nm] = $3; end[nm] = $3 + $4; prog = $5; first[nm] = ++nf; faddr[nf] = $3; fname[nf] = prog ":-"; split("", known) }
	$2 == "f" {
		if ($3 < at[nm] || $3 >= end[nm]) print "prof.sh: " prog ":" $4 " is outside its module" >"/dev/stderr"
		faddr[++nf] = $3
		fname[nf] = prog ":" $4
	}
	# k0 used the same places before k1 did
	$2 == "r" { w = who($5); at[++nm] = $3; end[nm] = $3 + $4; first[nm] = ++nf; faddr[nf] = $3; fname[nf] = w " by k2"; split("", known) }
	$2 == "k" && !began { began = $1 }
	$2 == "h" { hot[++nh] = who($3); after[nh] = ($1 - began) / 1000000 }
	$2 == "s" && nk {
		if (!($3 in known)) known[$3] = who(hex($3))
		w = known[$3]
		c[w]++
		sub(/:.*/, "", w)
		all[w]++
		n++
	}
	END {
		for (w in all) printf "1 %d %5.1f%%  %s\n", all[w], all[w] * 100 / n, w
		for (w in c) printf "2 %d %5.1f%%  %s\n", c[w], c[w] * 100 / n, w
		for (i = 1; i <= nh; i++) printf "3 %d %5.1f%%  %s, after %d ms\n", nh - i, n ? c[hot[i]] * 100 / n : 0, hot[i], after[i]
	}' "$t/names" - | sort -k 1,1n -k 2,2nr | awk -v top="${TOP:-40}" '
		$1 != was { was = $1; print "== " (was == 1 ? "time" : was == 2 ? "funcs" : "hot"); n = 0 }
		n++ < top { sub(/^[0-9]+ [0-9]+ /, ""); print }'
	echo "== counts"
	sort -k 3,3nr "$t/counts" | awk '{ printf "%10d  %s\n", $3, $2 }'
} >&2
exit $st
