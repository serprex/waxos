# pix shows a PNG & some JPEGs, which keys & the mouse zoom & move. What isn't a picture gives an error
tools="$tools waxwing"
build() {
	echo nothing >b.png
	printf '\377\330\377' >bad.jpg
	# a.png is red & green, then blue & white. It's in the middle, as large as it is
	pix_ 'b.png: Not a PNG' b.png a.png </dev/null
	is '-1,-1 ff0000; 0,-1 00ff00; -1,0 0000ff; 0,0 ffffff'
	mv p.ppm a.ppm
	# larger, by a key & the wheel, then as before. pix draws once for all that's there, so each has to wait for the last
	{ echo 'text 43'; sleep .3; echo 'wheel 0 -120'; sleep .3; } | pix_ '' a.png
	[ "$(pixels | wc -l)" -gt 4 ] || { echo "it's no larger"; exit 1; }
	{ echo 'text 45'; sleep .3; echo 'text 49'; sleep .3; } | pix_ '' a.png
	cmp a.ppm p.ppm

	# JPEGs of 16 by 16 pixels: red, a progressive one that's blue, & red as CMYK
	pix_ 'bad.jpg: ' bad.jpg red.jpg </dev/null
	all 'fe0000 256'
	pix_ '' cmyk.jpg </dev/null
	all 'fd0000 256'
	# the right arrow goes on to the next
	{ printf 'key 106 1\nkey 106 0\n'; sleep .3; } | pix_ '' red.jpg blue.jpg
	all '0000fe 256'
	pixels | head -n 1 | grep -qx -- '-8,-8 0000fe'
	# dragged 20 to the right & 10 down
	{ printf 'move 100 100\nbutton 272 1\nmove 120 110\nbutton 272 0\n'; sleep .3; } | pix_ '' red.jpg
	all 'fe0000 256'
	pixels | head -n 1 | grep -qx '12,2 fe0000'

	if pix b.png 2>/dev/null; then echo "it has nothing to show, but ended with 0"; exit 1; fi
}
# pix_ TEXT FILE ..: does what stdin has, then types q. What's shown last is in p.ppm, & TEXT, if there is any, was an error
pix_() {
	want=$1
	shift
	{ cat; echo 'text 113'; } | timeout 20 headless -g p.ppm pix "$@" 2>err
	if [ -n "$want" ]; then grep -q "^pix: $want" err; else [ ! -s err ]; fi || { echo "pix $*:"; cat err; exit 1; }
}
# what p.ppm has that isn't the 0x20 around the picture, as "X,Y COLOR" with 0,0 in the middle
pixels() {
	od -An -v -t x1 p.ppm | awk -v size="$(sed -n 2p p.ppm)" '
		BEGIN { split(size, s, " "); skip = 9 + length(size) - 1 }
		{
			for (i = 1; i <= NF; i++) {
				if (n++ < skip) continue
				p = p $i
				if (length(p) < 6) continue
				if (p != "202020") print k % s[1] - s[1] / 2 "," int(k / s[1]) - s[2] / 2, p
				k++
				p = ""
			}
		}'
}
is() {
	got=$(pixels | awk '{ printf "%s%s", s, $0; s = "; " }')
	[ "$got" = "$1" ] || { echo "it shows $got"; exit 1; }
}
# all COLORS: how many pixels there are of each
all() {
	got=$(pixels | awk '{ n[$2]++ } END { for (c in n) print c, n[c] }')
	[ "$got" = "$1" ] || { echo "it shows $got, not $1"; exit 1; }
}
