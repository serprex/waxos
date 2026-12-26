# a picture whose pixels are known, & a tone that does nothing but stay at 5000. What's done to it is drawn & told
cat >h.c <<'X'
#include <stdio.h>
#include <unistd.h>
#include <waxos/screen.h>
#include <waxos/sound.h>
static unsigned char p[12][16][4];
static short tone[4800][2];
static void dot(int x, int y, int r, int g, int b) { p[y][x][0] = r, p[y][x][1] = g, p[y][x][2] = b; }
int main(int argc, char **argv) {
	int s = waxos_screen(16, 12, 0), a = waxos_sound(48000, 2, 4800, 0);
	struct waxos_event e;
	if (s < 0 || a < 0 || isatty(0) || getchar() != EOF) return 9;
	for (int i = 0; i < 4800; i++) tone[i][0] = tone[i][1] = 5000;
	write(a, tone, sizeof tone);
	dot(0, 0, 255, 0, 0);
	dot(15, 11, 0, 0, 255);
	for (;;) {
		waxos_screen_put(s, p, 0, 0, 16, 12, 64);
		if (argc > 1) break;
		if (read(s, &e, sizeof e) != sizeof e) return 8;
		printf("%d %d %d\n", e.kind, e.code, e.value);
		if (e.kind == EVENT_MOVE) dot(e.code, e.value, 1, 2, 3);
		if (e.kind == EVENT_KEY && e.code == 1) break;
	}
	fsync(a);
	return 4;
}
X
ok 0 '' c17 -o h h.c
printf 'key 16 1\ntext 113\nkey 16 0\nmove 3 2\nbutton 272 1\nbutton 272 0\nwheel 0 -120\nkey 1 1' >h.in
ok 4 '1 16 1\n2 0 113\n1 16 0\n3 3 2\n5 272 1\n5 272 0\n6 0 -120\n1 1 1\n' headless -g h.ppm -a h.wav ./h <h.in
# byte 1 on: the header is 13 bytes, then come 3 for each pixel
bytes() { od -An -v -t u1 "$1" | tr -s ' ' '\n' | sed '/^$/d'; }
ok 0 'P6\n16 12\n255\n' head -n 3 h.ppm
bytes h.ppm >h.txt
ok 0 '14 255\n119 1\n120 2\n121 3\n589 255\n589\n' awk 'NR > 13 && $1 { print NR, $1 } END { print NR }' h.txt
# all of the tone, & nothing else is heard
bytes h.wav | tail -n +45 >w.txt
ok 0 '9600 of 5000\n' awk 'NR % 2 { low = $1; next } low + $1 * 256 { if (low + $1 * 256 != 5000) bad = 1; n++ } END { print n " of " (bad ? "others" : 5000) }' w.txt
ok 4 '' headless ./h x
ok 4 '' headless -g h2.ppm ./h x
# it needs a screen that's open, but not for ever: the utility's end is the end
ok 3 '' headless sh -c 'exit 3' <h.in
bad 1 '' headless -g none.ppm true
bad 2 '' headless
bad 127 '' headless nosuch
echo 'key 5' | bad 2 '' headless ./h
echo 'jump 5 5' | bad 2 '' headless ./h
# two at once each have their own, & in a box it needs no -s
ok 4 '' sh -c 'headless ./h x & headless -g h3.ppm ./h x; e=$?; wait $! && e=0; exit $e'
ok 0 '' cmp h2.ppm h3.ppm
ok 4 '' headless box -r -d . / ./h x
# those it starts can end before others do
ok 4 '' headless -g h4.ppm sh -c 'true; (true); sh -c "true; ./h x"'
ok 0 '' cmp h2.ppm h4.ppm
