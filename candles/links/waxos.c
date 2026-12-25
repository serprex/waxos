// Links' pictures on waxos's screen. It takes the place of framebuf.c, so Links knows it as the driver fb. -mode 1024x768 picks another size
#include "cfg.h"
#include "links.h"
#include <fcntl.h>
#include <waxos/screen.h>

extern struct graphics_driver fb_driver;
#define DEV current_virtual_device

static int screen = -1;
static uint32_t *pixels;	// blue first, as Links has no 4 byte format with red first
static struct rect dirty;	// what the screen doesn't show yet
static unsigned char *mode;

static void show(void *p) {
	static uint32_t *out;
	int w = dirty.x2 - dirty.x1, h = dirty.y2 - dirty.y1;
	if (screen < 0 || w <= 0 || h <= 0) return;
	if (!out) out = mem_alloc((size_t)fb_driver.x * fb_driver.y * 4);
	for (int y = 0; y < h; y++) {
		uint32_t *from = pixels + (dirty.y1 + y) * fb_driver.x + dirty.x1, *to = out + y * w;
		for (int x = 0; x < w; x++) to[x] = from[x] >> 16 & 0xff | from[x] & 0xff00 | (from[x] & 0xff) << 16;
	}
	if (waxos_screen_put(screen, out, dirty.x1, dirty.y1, w, h, w * 4) < 0 && errno == EAGAIN) {
		register_bottom_half(show, NULL);
		return;
	}
	memset(&dirty, 0, sizeof dirty);
}
static void touch(int x1, int y1, int x2, int y2) {
	if (dirty.x1 >= dirty.x2) dirty.x1 = x1, dirty.y1 = y1, dirty.x2 = x2, dirty.y2 = y2;
	if (x1 < dirty.x1) dirty.x1 = x1;
	if (y1 < dirty.y1) dirty.y1 = y1;
	if (x2 > dirty.x2) dirty.x2 = x2;
	if (y2 > dirty.y2) dirty.y2 = y2;
	register_bottom_half(show, NULL);
}

// ---- keys & the mouse

// Links' key for each of Linux's that has no text
static int special(int code) {
	switch (code) {
	case 1: return KBD_ESC;
	case 14: return KBD_BS;
	case 15: return KBD_TAB;
	case 28: case 96: return KBD_ENTER;
	case 102: return KBD_HOME;
	case 103: return KBD_UP;
	case 104: return KBD_PAGE_UP;
	case 105: return KBD_LEFT;
	case 106: return KBD_RIGHT;
	case 107: return KBD_END;
	case 108: return KBD_DOWN;
	case 109: return KBD_PAGE_DOWN;
	case 110: return KBD_INS;
	case 111: return KBD_DEL;
	case 87: return KBD_F11;
	case 88: return KBD_F12;
	}
	return code >= 59 && code <= 68 ? KBD_F1 - (code - 59) : 0;
}
static void key(int code, int value) {
	// what the keys have on them on an American keyboard. There's no text for them while ctrl or alt is down
	static const char plain[] = "\0\0001234567890-=\0\0qwertyuiop[]\0\0asdfghjkl;'`\0\\zxcvbnm,./";
	static int shift, ctrl, alt;
	int flags, k;
	if (code == 42 || code == 54) shift = value != 0;
	if (code == 29 || code == 97) ctrl = value != 0;
	if (code == 56) alt = value != 0;
	if (!value) return;
	flags = (shift ? KBD_SHIFT : 0) | (ctrl ? KBD_CTRL : 0) | (alt ? KBD_ALT : 0);
	k = special(code);
	if (!k && (ctrl || alt) && code < (int)sizeof plain) k = plain[code];
	if (alt && k >= '0' && k <= '9') switch_virtual_device((k - '0' + 9) % 10);
	else if (k && DEV && DEV->keyboard_handler) DEV->keyboard_handler(DEV, k, flags);
}
static void events(void *p) {
	static int x, y, button = -1, wheel;
	struct waxos_event ev[32];
	ssize_t n = read(screen, ev, sizeof ev);
	for (int i = 0; i < n / (ssize_t)sizeof *ev; i++) {
		int code = ev[i].code, value = ev[i].value;
		int what = -1;
		switch (ev[i].kind) {
		case EVENT_KEY: key(code, value); break;
		case EVENT_TEXT: if (DEV && DEV->keyboard_handler) DEV->keyboard_handler(DEV, value, 0); break;
		case EVENT_DRAW: touch(0, 0, fb_driver.x, fb_driver.y); break;
		case EVENT_MOVE:
			x = code;
			y = value;
			what = button < 0 ? B_MOVE : button | B_DRAG;
			break;
		case EVENT_BUTTON:
			if (code < 0x110 || code > 0x114) break;
			what = code == 0x110 ? B_LEFT : code == 0x111 ? B_RIGHT : code == 0x112 ? B_MIDDLE : code == 0x113 ? B_FOURTH : B_FIFTH;
			button = value ? what : -1;
			what |= value ? B_DOWN : B_UP;
			break;
		case EVENT_WHEEL:
			for (wheel += value; wheel >= 120 || wheel <= -120; wheel += wheel < 0 ? 120 : -120)
				if (DEV && DEV->mouse_handler) DEV->mouse_handler(DEV, x, y, (wheel < 0 ? B_WHEELUP : B_WHEELDOWN) | B_MOVE);
		}
		if (what >= 0 && DEV && DEV->mouse_handler) DEV->mouse_handler(DEV, x, y, what);
	}
}

// ---- the driver

static unsigned char *init(unsigned char *param, unsigned char *display) {
	int w = 800, h = 600;
	if (param && *param && (sscanf((char *)param, "%dx%d", &w, &h) != 2 || w < 160 || h < 120 || w > 8192 || h > 8192))
		return stracpy((unsigned char *)"-mode is a size, as 800x600\n");
	screen = waxos_screen(w, h, O_CLOEXEC | O_NONBLOCK);
	if (screen < 0)
		return stracpy((unsigned char *)(errno == ENODEV ? "there's no screen here\n" : errno == EBUSY ? "another program has the screen\n" : "can't open the screen\n"));
	mode = stracpy(param ? param : (unsigned char *)"");
	pixels = mem_calloc((size_t)w * h * 4);
	fb_driver.x = w;
	fb_driver.y = h;
	fb_driver.depth = 196;
	fb_driver.get_color = get_color_fn(196);
	init_virtual_devices(&fb_driver, 10);
	set_handlers(screen, events, NULL, NULL);
	return NULL;
}
static void shutdown_driver(void) {
	set_handlers(screen, NULL, NULL, NULL);
	unregister_bottom_half(show, NULL);
	close(screen);
	screen = -1;
	shutdown_virtual_devices();
	mem_free(pixels);
	mem_free(mode);
}
static void after_fork(void) { close(screen); }
static unsigned char *get_param(void) { return mode; }

static int get_empty_bitmap(struct bitmap *b) {
	b->flags = NULL;
	b->skip = (ssize_t)b->x * 4;
	b->data = b->x && (size_t)b->y > MAX_SIZE_T / 8 / b->x ? NULL : mem_alloc_mayfail((size_t)b->x * b->y * 4);
	return b->data ? 0 : -1;
}
static void register_bitmap(struct bitmap *b) {}
static void unregister_bitmap(struct bitmap *b) { if (b->data) mem_free(b->data); }
static void *prepare_strip(struct bitmap *b, int top, int lines) { return b->data ? (char *)b->data + b->skip * top : NULL; }
static void commit_strip(struct bitmap *b, int top, int lines) {}

// cuts a rectangle to what may be drawn on. 0 when that's nothing
static int clip(struct graphics_device *dev, struct rect *r) {
	if (dev != DEV) return 0;
	if (r->x1 < dev->clip.x1) r->x1 = dev->clip.x1;
	if (r->y1 < dev->clip.y1) r->y1 = dev->clip.y1;
	if (r->x2 > dev->clip.x2) r->x2 = dev->clip.x2;
	if (r->y2 > dev->clip.y2) r->y2 = dev->clip.y2;
	return r->x1 < r->x2 && r->y1 < r->y2;
}
static void draw_bitmap(struct graphics_device *dev, struct bitmap *b, int x, int y) {
	struct rect r = { x, x + b->x, y, y + b->y };
	if (!b->data || !clip(dev, &r)) return;
	for (int i = r.y1; i < r.y2; i++)
		memcpy(pixels + i * fb_driver.x + r.x1, (char *)b->data + (i - y) * b->skip + (r.x1 - x) * 4, (r.x2 - r.x1) * 4);
	touch(r.x1, r.y1, r.x2, r.y2);
}
static void fill(struct graphics_device *dev, int x1, int y1, int x2, int y2, long color) {
	struct rect r = { x1, x2, y1, y2 };
	if (!clip(dev, &r)) return;
	for (int y = r.y1; y < r.y2; y++)
		for (int x = r.x1; x < r.x2; x++) pixels[y * fb_driver.x + x] = color;
	touch(r.x1, r.y1, r.x2, r.y2);
}
static void draw_hline(struct graphics_device *dev, int left, int y, int right, long color) { fill(dev, left, y, right, y + 1, color); }
static void draw_vline(struct graphics_device *dev, int x, int top, int bottom, long color) { fill(dev, x, top, x + 1, bottom, color); }
static int scroll(struct graphics_device *dev, struct rect_set **set, int dx, int dy) {
	struct rect to = { dev->clip.x1 + dx, dev->clip.x2 + dx, dev->clip.y1 + dy, dev->clip.y2 + dy };
	if (!clip(dev, &to)) return 1;
	for (int i = 0, h = to.y2 - to.y1; i < h; i++) {
		// from the end when it goes down, as rows would be written before they're read
		uint32_t *p = pixels + (dy > 0 ? to.y2 - 1 - i : to.y1 + i) * fb_driver.x + to.x1;
		memmove(p, p - dy * fb_driver.x - dx, (to.x2 - to.x1) * 4);
	}
	touch(to.x1, to.y1, to.x2, to.y2);
	return 1;
}

struct graphics_driver fb_driver = {
	.name = (unsigned char *)"fb",
	.init_driver = init,
	.init_device = init_virtual_device,
	.shutdown_device = shutdown_virtual_device,
	.shutdown_driver = shutdown_driver,
	.after_fork = after_fork,
	.get_driver_param = get_param,
	.get_empty_bitmap = get_empty_bitmap,
	.register_bitmap = register_bitmap,
	.prepare_strip = prepare_strip,
	.commit_strip = commit_strip,
	.unregister_bitmap = unregister_bitmap,
	.draw_bitmap = draw_bitmap,
	.fill_area = fill,
	.draw_hline = draw_hline,
	.draw_vline = draw_vline,
	.scroll = scroll,
	.flags = GD_UNICODE_KEYS,
};
