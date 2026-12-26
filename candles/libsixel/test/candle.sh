# img2sixel makes a picture of 2 by 2 pixels, & some of its own, into sixels
tools="$tools posix"
build() {
	img2sixel a.png >a.six
	# 2 rows are the 2 low bits of a sixel: its left column has red above blue
	esc=$(printf '\033')
	grep -q "${esc}P.*q\"1;1;2;2" a.six || { od -c a.six; exit 1; }
	for f in snake.png snake.jpg snake.gif; do
		img2sixel ../libsixel-$version/images/$f >$f.six
		[ "$(wc -c <$f.six)" -gt 100000 ]
	done
}
