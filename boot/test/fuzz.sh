#!/bin/sh
# Takes out, swaps, or puts in words at random in a source, & checks that wa refuses it whenever wasm-tools does. Run by hand.
#   ./boot/test/fuzz.sh N FILE WA ..     from the top dir. WA .. being the command that runs wa. N is how many times
# FILE has to have no include. The sources that differ stay in out/fuzz.
# With OLD, a wa that doesn't check types, it also finds what's valid but refused. Then FILE can't use inferred types
set -e
n=$1 file=$2
shift 2
d=out/fuzz
rm -rf "$d"
mkdir -p "$d"
i=0 bad=0 built=0
while [ $i -lt "$n" ]; do
	i=$((i + 1))
	f=$d/$i.wa
	awk -v seed="$$$i" '
		BEGIN { srand(seed) }
		{ line[NR] = $0; if (!/["#(\047]/) for (k = 1; k <= NF; k++) { at[++n] = NR; col[n] = k } }
		END {
			p = int(rand() * n) + 1
			q = int(rand() * n) + 1
			split(line[at[q]], w)
			with = w[col[q]]
			m = split(line[at[p]], w)
			how = int(rand() * 4)
			if (how == 0) w[col[p]] = ""
			else if (how == 1) w[col[p]] = with
			else if (how == 2) w[col[p]] = with " " w[col[p]]
			else if (col[p] < m) { with = w[col[p]]; w[col[p]] = w[col[p] + 1]; w[col[p] + 1] = with }
			s = ""
			for (k = 1; k <= m; k++) s = s w[k] " "
			line[at[p]] = s
			for (k = 1; k <= NR; k++) print line[k]
		}
	' "$file" >"$f"
	if "$@" "$f" "$d/x" 2>"$d/err"; then
		built=$((built + 1))
		if ! wasm-tools validate --features all "$d/x" 2>"$d/err"; then
			echo "$f: not valid, but wa takes it: $(sed -n 4p "$d/err")"
			bad=$((bad + 1))
			continue
		fi
	elif [ "$OLD" ] && WAXBIN=$OLD "$@" "$f" "$d/x" 2>"$d/err2" && wasm-tools validate --features all "$d/x" 2>"$d/err2"; then
		echo "$f: valid, but wa refuses it: $(cat "$d/err")"
		bad=$((bad + 1))
		continue
	fi
	rm "$f"
done
echo "$n sources, $built built, $bad wrong"
[ $bad = 0 ] && rm -r "$d"
