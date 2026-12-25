// pix FILE ..    shows PNG & JPEG pictures. candle.sh has the keys.
// Status: 0, 1 when there's no screen or none of the files is a picture, 2 when used wrong
#include <errno.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <jpeglib.h>
#include <png.h>
#include <waxos/screen.h>

enum { BACK = 0x20 };
static int screen, sw, sh;
static uint32_t *out;
static unsigned char *pic;	// 3 bytes a pixel
static int w, h;
static double zoom, cx, cy;	// the point of the picture that's in the middle of the screen

static int load_png(const char *name, FILE *f) {
	png_image in = { .version = PNG_IMAGE_VERSION };
	png_color back = { BACK, BACK, BACK };
	unsigned char *p = NULL;
	if (!png_image_begin_read_from_stdio(&in, f)) goto bad;
	in.format = PNG_FORMAT_RGB;
	if (in.width > INT32_MAX / 3 / in.height) {
		fprintf(stderr, "pix: %s: it's too large\n", name);
		png_image_free(&in);
		return 0;
	}
	if (!(p = malloc(PNG_IMAGE_SIZE(in)))) {
		fprintf(stderr, "pix: %s: no memory\n", name);
		png_image_free(&in);
		return 0;
	}
	if (!png_image_finish_read(&in, &back, p, 0, NULL)) goto bad;
	free(pic);
	pic = p;
	w = in.width;
	h = in.height;
	return 1;
bad:
	fprintf(stderr, "pix: %s: %s\n", name, in.message);
	free(p);
	return 0;
}
struct jpeg_error { struct jpeg_error_mgr mgr; jmp_buf bad; };
static void jpeg_bad(j_common_ptr in) { longjmp(((struct jpeg_error *)in->err)->bad, 1); }
// warnings, as of a file that's cut short. What there is of it is shown
static void jpeg_quiet(j_common_ptr in) { (void)in; }
static int load_jpeg(const char *name, FILE *f) {
	struct jpeg_decompress_struct in;
	struct jpeg_error err;
	unsigned char *volatile p = NULL, *volatile line = NULL;
	char why[JMSG_LENGTH_MAX];
	in.err = jpeg_std_error(&err.mgr);
	err.mgr.error_exit = jpeg_bad;
	err.mgr.output_message = jpeg_quiet;
	if (setjmp(err.bad)) {
		err.mgr.format_message((j_common_ptr)&in, why);
		fprintf(stderr, "pix: %s: %s\n", name, why);
		goto bad;
	}
	jpeg_create_decompress(&in);
	jpeg_stdio_src(&in, f);
	jpeg_read_header(&in, TRUE);
	// it can't make RGB of CMYK
	int cmyk = in.num_components == 4;
	in.out_color_space = cmyk ? JCS_CMYK : JCS_RGB;
	jpeg_start_decompress(&in);
	if (in.output_width > INT32_MAX / 3 / in.output_height) {
		fprintf(stderr, "pix: %s: it's too large\n", name);
		goto bad;
	}
	if (!(p = malloc((size_t)in.output_width * in.output_height * 3)) || !(line = malloc((size_t)in.output_width * 4))) {
		fprintf(stderr, "pix: %s: no memory\n", name);
		goto bad;
	}
	while (in.output_scanline < in.output_height) {
		unsigned char *to = p + (size_t)in.output_scanline * in.output_width * 3;
		JSAMPROW row = cmyk ? line : to;
		jpeg_read_scanlines(&in, &row, 1);
		if (!cmyk) continue;
		for (unsigned x = 0; x < in.output_width; x++, row += 4, to += 3)
			for (int i = 0; i < 3; i++)
				// Adobe's has 255 for no ink
				to[i] = in.saw_Adobe_marker ? row[i] * row[3] / 255 : (255 - row[i]) * (255 - row[3]) / 255;
	}
	w = in.output_width;
	h = in.output_height;
	jpeg_destroy_decompress(&in);
	free(line);
	free(pic);
	pic = p;
	return 1;
bad:
	jpeg_destroy_decompress(&in);
	free(line);
	free(p);
	return 0;
}
static int load(const char *name) {
	unsigned char start[2];
	FILE *f = fopen(name, "rb");
	if (!f) {
		fprintf(stderr, "pix: %s: %s\n", name, strerror(errno));
		return 0;
	}
	int jpeg = fread(start, 1, 2, f) == 2 && start[0] == 0xff && start[1] == 0xd8;
	rewind(f);
	int ok = jpeg ? load_jpeg(name, f) : load_png(name, f);
	fclose(f);
	return ok;
}
// the whole picture, as large as there's room for, but no larger than it is
static void fit(void) {
	zoom = (double)sw / w < (double)sh / h ? (double)sw / w : (double)sh / h;
	if (zoom > 1) zoom = 1;
	cx = w / 2.0;
	cy = h / 2.0;
}
// the picture's first & last + 1 pixel that screen pixel i covers. 0 when it's beside the picture
static int span(int i, int size, double mid, int max, int *from, int *to) {
	double a = mid + (i - size / 2.0) / zoom, b = a + 1 / zoom;
	if (b <= 0 || a >= max) return 0;
	*from = a < 0 ? 0 : (int)a;
	*to = b > max ? max : (int)b;
	if (*to <= *from) *to = *from + 1;
	return 1;
}
static void draw(void) {
	for (int y = 0; y < sh; y++) {
		int y0, y1, x0, x1, in = span(y, sh, cy, h, &y0, &y1);
		for (int x = 0; x < sw; x++) {
			unsigned r = BACK, g = BACK, b = BACK;
			if (in && span(x, sw, cx, w, &x0, &x1)) {
				uint64_t rs = 0, gs = 0, bs = 0;
				unsigned n = (unsigned)(x1 - x0) * (y1 - y0);
				for (int v = y0; v < y1; v++) {
					const unsigned char *p = pic + ((size_t)v * w + x0) * 3;
					for (int u = x0; u < x1; u++, p += 3) rs += p[0], gs += p[1], bs += p[2];
				}
				r = rs / n, g = gs / n, b = bs / n;
			}
			out[y * sw + x] = r | g << 8 | b << 16;
		}
	}
	waxos_screen_put(screen, out, 0, 0, sw, sh, sw * 4);
}
// zooms by f. What's at x, y on the screen stays there
static void zoom_at(double f, int x, int y) {
	double z = zoom * f;
	if (z < 0.01 || z > 64) return;
	cx += (x - sw / 2.0) * (1 / zoom - 1 / z);
	cy += (y - sh / 2.0) * (1 / zoom - 1 / z);
	zoom = z;
}

int main(int argc, char **argv) {
	struct waxos_screen_info info;
	int at = 0, x = 0, y = 0, drag = 0;
	if (argc < 2) {
		fputs("usage: pix FILE ..\n", stderr);
		return 2;
	}
	int left = argc - 1;	// how many may still be pictures
	argv++;
	while (!load(argv[at])) {
		argv[at++] = NULL;
		if (!--left) return 1;
	}
	screen = waxos_screen(sw = 800, sh = 600, 0);
	if (screen >= 0 && !waxos_screen_info(screen, &info) && info.window_w >= 160 && info.window_h >= 120) {
		close(screen);
		screen = waxos_screen(sw = info.window_w, sh = info.window_h, 0);
	}
	if (screen < 0) {
		fprintf(stderr, "pix: %s\n", errno == ENODEV ? "there's no screen here" : errno == EBUSY ? "another program has the screen" : strerror(errno));
		return 1;
	}
	if (!(out = malloc((size_t)sw * sh * 4))) return fputs("pix: no memory\n", stderr), 1;
	fit();
	draw();
	for (;;) {
		struct waxos_event ev[32];
		ssize_t n = read(screen, ev, sizeof ev);
		int to = 0, dirty = 0;
		if (n <= 0) return n < 0;
		for (int i = 0; i < n / (ssize_t)sizeof *ev; i++) {
			int code = ev[i].code, value = ev[i].value;
			switch (ev[i].kind) {
			case EVENT_DRAW: dirty = 1; break;
			case EVENT_KEY:
				if (!value) break;
				if (code == 1) return 0;
				if (code == 106 || code == 109) to = 1;
				if (code == 105 || code == 104 || code == 14) to = -1;
				break;
			case EVENT_TEXT:
				if (value == 'q') return 0;
				if (value == ' ') to = 1;
				if (value == '+' || value == '=') zoom_at(1.25, sw / 2, sh / 2), dirty = 1;
				if (value == '-') zoom_at(0.8, sw / 2, sh / 2), dirty = 1;
				if (value == '0') fit(), dirty = 1;
				if (value == '1') zoom_at(1 / zoom, sw / 2, sh / 2), dirty = 1;
				break;
			case EVENT_WHEEL:
				if (value) zoom_at(value < 0 ? 1.25 : 0.8, x, y), dirty = 1;
				break;
			case EVENT_BUTTON:
				if (code == 0x110) drag = value;
				break;
			case EVENT_MOVE:
				if (drag) cx -= (code - x) / zoom, cy -= (value - y) / zoom, dirty = 1;
				x = code;
				y = value;
			}
		}
		if (to && left > 1) {
			do {
				at = (at + to + argc - 1) % (argc - 1);
				if (argv[at] && load(argv[at])) break;
				if (argv[at]) argv[at] = NULL, left--;
			} while (left);
			if (!left) return 1;
			fit();
			dirty = 1;
		}
		if (dirty) draw();
	}
}
