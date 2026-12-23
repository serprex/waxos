#!/bin/sh
# Writes seed.hex from seed.s, for after a change to seed.s. Only this needs an x86 assembler & objcopy
#   sh boot/seed/hex.sh      from the top dir
set -e
d=boot/seed
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export LC_ALL=C
as --32 -aln="$t/list" -o "$t/o" $d/seed.s
objcopy -O binary -j .text "$t/o" "$t/bin"
od -An -v -tx1 "$t/bin" | tr -s ' ' '\n' | sed '/^$/d' >"$t/bytes"
{
	cat <<'EOF'
the seed, which boots with nothing under it & runs raw wasm. Made from seed.s by hex.sh, see there for how it works.
See hex.hex for how to read this. Names in brackets are labels in seed.s

EOF
	# the listing says where the bytes of each line start, & the bytes come from the file
	awk -v bytes="$t/bytes" '
	function flush(  i, s) {
		if (at == "") return
		for (i = at; i < to; i++) { s = s (s == "" ? "" : " ") b[i]; if (i % 16 == at % 16 + 15 || (i - at) % 16 == 15) { if (i < to - 1) { print s; s = "" } } }
		print s (note == "" ? "" : "  " note)
	}
	function hex(s,  i, n) {
		s = tolower(s)
		for (i = 1; i <= length(s); i++) n = n * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1
		return n
	}
	BEGIN { while ((getline x < bytes) > 0) { gsub(/a/, ":", x); gsub(/b/, ";", x); gsub(/c/, "<", x); gsub(/d/, "=", x); gsub(/e/, ">", x); gsub(/f/, "?", x); b[total++] = x } }
	# line number, place, bytes, then a tab & the source. Lines that go on have no source
	!/^ *[0-9]+ / { next }
	{
		tab = index($0, "\t")
		src = tab ? substr($0, tab + 1) : ""
		n = split(tab ? substr($0, 1, tab - 1) : $0, f, " ")
		if (match(src, /^[a-z][a-z0-9]*:/)) { lab = substr(src, 1, RLENGTH - 1); if (lab !~ /[0-9]/) { pend = lab } }
		if (n < 3 || f[2] !~ /^[0-9a-f][0-9a-f][0-9a-f][0-9a-f]$/ || f[1] == last) next
		last = f[1]
		to = hex(f[2])
		flush()
		at = to
		if (pend != "") { print "\n(" pend ")"; pend = "" }
		note = ""
		if (match(src, /#.*/)) { note = substr(src, RSTART + 1); sub(/^ */, "", note) }
		if (note ~ /[0-9:;<=>?]/) { print "hex.sh: hex would read some of this comment: " note >"/dev/stderr"; bad = 1; exit 1 }
	}
	END { if (bad) exit 1; to = total; flush() }' "$t/list"
} >"$t/hex"
cp "$t/hex" $d/seed.hex
