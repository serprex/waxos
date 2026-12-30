#!/bin/sh
# Writes the seed.h0 of each CPU from its seed.wa, & x86's uefi.h0 from uefi.wa, for after a change to those. No other assembler is needed
#   ./boot/seed/h0.sh HOST OUT      from the top dir, as boot.sh has them
set -e
host=$(cd "$(dirname "$1")" && pwd)/${1##*/}
out=$(cd "$2" && pwd)
d=boot/seed
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export LC_ALL=C
cp "$out/bin/wa" "$out/bin/h0" "$t"
export WAXBIN="$t"

# puts `N line` before what's on each line of func seed & of macros that take many lines. notes gets each N's label & comment
# numbers NAME FROM: FROM is what's added to N, so that files differ
numbers() {
	awk -v from="$2" -v notes="$t/notes" '
	/^func seed$|^macro .*{$/ { on = 1; print; next }
	/^(end|})/ { on = 0 }
	on && /^\t[^#]/ {
		n = NR + from
		lab = note = ""
		if (match($0, /label [a-z_]+( |$)/)) { lab = substr($0, RSTART + 6, RLENGTH - 6); sub(/ $/, "", lab) }
		if (match($0, /\t#.*/)) { note = substr($0, RSTART + 2); sub(/^ */, "", note) }
		if (note ~ /[0-9:;<=>?]/) { print "h0.sh: h0 would read some of this comment: " note >"/dev/stderr"; exit 1 }
		print n "\t" lab "\t" note >>notes
		print "\t" n " line " substr($0, 2)
		next
	}
	{ print }' "$d/$1" >"$t/$1"
}
mkdir "$t/x86" "$t/arm64" "$t/riscv"
numbers asm.wa 0
numbers risc.wa 10000
numbers arm64/ins.wa 30000
numbers riscv/ins.wa 40000
numbers x86/ins.wa 50000
# uefi reads the new seed.h0 of x86, so it comes after that
for f in x86/seed arm64/seed riscv/seed x86/uefi; do
	case $f in
	*/uefi)
		hex=$d/x86/seed.h0
		what='the loader, a UEFI program that has the seed in it. Made' ;;
	*)
		hex=boot/h0.h0
		what='the seed, which boots with nothing under it & runs raw wasm. Made' ;;
	esac
	grep -v '^2[0-9][0-9][0-9][0-9]	' "$t/notes" >"$t/n2" || :
	mv "$t/n2" "$t/notes"
	numbers $f.wa 20000
	"$host" wa "$t/$f.wa" "$t/prog"
	"$host" prog <$hex >"$t/lines"
	{
		echo "$what from the .wa of the same name, see there for how it works."
		echo 'Names in brackets are labels'
		awk '
		function flush(  i, s) {
			for (i = 1; i <= n; i++) {
				s = s (s == "" ? "" : " ") b[i]
				if (i % 16 == 0 && i < n) { print s; s = "" }
			}
			if (n) print s (note == "" ? "" : "  " note)
			n = 0
		}
		BEGIN { FS = "\t" }
		FNR == NR { labels[$1] = $2; notes[$1] = $3; next }
		/^@/ {
			flush()
			split($0, f, " ")
			at = substr(f[1], 2) + 0
			if (labels[at] != "") print "\n(" labels[at] ")"
			note = notes[at]
			n = split($0, f, " ") - 1
			for (i = 1; i <= n; i++) b[i] = f[i + 1]
			next
		}
		END { flush() }' "$t/notes" "$t/lines"
	} >"$t/$f.h0"
	# the notes can't have changed a byte
	WAXBIN="$out/bin" "$host" wa $d/$f.wa "$t/plain"
	"$host" plain <$hex | "$host" h0 >"$t/want"
	"$host" h0 <"$t/$f.h0" | cmp - "$t/want"
	cp "$t/$f.h0" $d/$f.h0
done
