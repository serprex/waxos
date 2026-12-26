// For dev.sh. dev picture: shows one, in parts. dev tone RATE CHANNELS HZ LOUD MS: plays a square wave.
// dev events: shows the picture & says what happens, till q is up. h, a, & s have the mouse held, without an arrow, & seen
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <waxos/screen.h>
#include <waxos/sound.h>

static int ok(int r, const char *what) {
	if (r == -1) { perror(what); exit(1); }
	return r;
}
static void check(int good, const char *what) {
	if (!good) { fprintf(stderr, "%s\n", what); exit(1); }
}
static unsigned px[48][64];

static void draw(void) {
	for (int y = 0; y < 48; y++) for (int x = 0; x < 64; x++) px[y][x] = x * 4 | y * 5 << 8 | (x ^ y) << 16;
}
static void picture(void) {
	struct waxos_screen_info in;
	// so that our fds aren't os's
	open("dev.c", O_RDONLY | O_CLOEXEC);
	int fd = ok(waxos_screen(64, 48, 0), "screen");
	ok(waxos_screen_info(fd, &in), "info");
	check(in.w == 64 && in.h == 48, "size");
	draw();
	ok(waxos_screen_put(fd, px, 0, 0, 64, 48, 256), "put");
	// & then 16 by 8 of it at 40, 30, from 8, 4 on
	ok(waxos_screen_put(fd, &px[4][8], 40, 30, 16, 8, 256), "part");
	check(waxos_screen_put(fd, px, 50, 30, 16, 8, 256) == -1 && errno == EINVAL, "outside");
	check(waxos_screen_mouse(fd, MOUSE_HELD) == -1 && errno == ENODEV, "mouse");
	struct pollfd p = { fd, POLLIN | POLLOUT };
	check(poll(&p, 1, 0) == 1 && p.revents == POLLOUT, "poll");
	close(fd);
}
static void events(void) {
	struct waxos_screen_info in;
	struct waxos_event e[16];
	int fd = ok(waxos_screen(64, 48, 0), "screen");
	draw();
	ok(waxos_screen_put(fd, px, 0, 0, 64, 48, 256), "put");
	ok(waxos_screen_put(fd, &px[4][8], 40, 30, 16, 8, 256), "part");
	ok(waxos_screen_info(fd, &in), "info");
	printf("info %d %d %d\n", in.w, in.h, in.input);
	fflush(stdout);
	for (;;) {
		int n = ok(read(fd, e, sizeof e), "read") / sizeof *e;
		for (int i = 0; i < n; i++) {
			printf("event %d %d %d\n", e[i].kind, e[i].code, e[i].value);
			fflush(stdout);
			if (e[i].kind != EVENT_KEY || e[i].value) continue;
			if (e[i].code == 16) return;
			int how = e[i].code == 35 ? MOUSE_HELD : e[i].code == 30 ? MOUSE_HIDDEN : e[i].code == 31 ? MOUSE_SEEN : -1;
			if (how >= 0) ok(waxos_screen_mouse(fd, how), "mouse");
		}
	}
}
static void tone(int rate, int chans, int hz, int loud, int ms) {
	int all = rate / 100 * ms / 10;
	struct waxos_sound_info in;
	short b[512];
	int fd = ok(waxos_sound(rate, chans, 2048, 0), "sound");
	for (int i = 0; i < all;) {
		int n = 0;
		for (; n < 512 / chans && i < all; n++, i++)
			for (int c = 0; c < chans; c++) b[n * chans + c] = i * 2 * hz / rate % 2 ? -loud : loud;
		check(ok(write(fd, b, n * chans * 2), "write") == n * chans * 2, "write");
	}
	ok(fsync(fd), "fsync");
	ok(waxos_sound_info(fd, &in), "info");
	check(!in.waiting && !in.held && in.played == all, "played");
	// more can be silent when all else is busy
	fprintf(stderr, "%u of %d were silent\n", in.silent, all);
	close(fd);
}
int main(int argc, char **argv) {
	if (argc > 5) tone(atoi(argv[1]), atoi(argv[2]), atoi(argv[3]), atoi(argv[4]), atoi(argv[5]));
	else if (argc > 1) events();
	else picture();
}
