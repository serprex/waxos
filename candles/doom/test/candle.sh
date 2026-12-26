# Doom plays a demo, which has to end where it always does, & then a level, which has to be seen & heard
tools="$tools waxwing" source=
build() {
	export HOME=/tmp
	# in turn, as both would have their music in /tmp/doom.mid. The demo ends with a message, as an error
	headless -g demo.ppm timeout 60 doom -timedemo demo1 </dev/null >demo 2>&1 || :
	headless -g level.ppm -a level.wav timeout 5 doom -warp 1 1 </dev/null >level 2>&1 || :
	grep -q '^timed 7117 gametics' demo || { cat demo; echo "the demo went another way"; exit 1; }
	for p in demo level; do
		[ "$(head -n 3 $p.ppm | tr "\n" " ")" = "P6 320 200 255 " ] || { cat $p; echo "no picture of the $p"; exit 1; }
		n=$(colors $p.ppm)
		[ "$n" -gt 50 ] || { echo "a picture of the $p with $n colors"; exit 1; }
	done
	# music is heard most of the time. Each line has 4 frames, of which the first is enough
	od -An -v -t d2 level.wav | awk 'NR > 3 && ($1 > 200 || $1 < -200) { n++ } END { if (n < 6000) { print "music in " n + 0 " of " NR; exit 1 } }'
}
# how many there are in a picture. Its header has 15 bytes
colors() {
	od -An -v -t x1 "$1" | awk '{ for (i = 1; i <= NF; i++) if (++n > 15) { p = p $i; if (n % 3 == 0) { if (!(p in c)) all++; c[p]; p = "" } } } END { print all }'
}
