// What Doom needs of waxos: a screen, keys, the time, sound effects, & a clock for the chip that plays its music
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <waxos/screen.h>
#include <waxos/sound.h>
#include "doomgeneric.h"
#include "doomkeys.h"
#include "d_event.h"
#include "doomstat.h"
#include "m_controls.h"
#include "deh_str.h"
#include "i_sound.h"
#include "m_misc.h"
#include "w_wad.h"
#include "z_zone.h"
#include "opl.h"
#include "opl3.h"
#include "opl_queue.h"

extern int messageToPrint;	// in m_menu.c. It asks yes or no
static void sound_fill(void);

// ---- the screen, keys, mouse & gamepad

static int screen = -1;

void DG_Init(void) {
	screen = waxos_screen(DOOMGENERIC_RESX, DOOMGENERIC_RESY, 0);
	if (screen < 0) {
		fprintf(stderr, "doom: %s\n", errno == ENODEV ? "there's no screen here" : errno == EBUSY ? "another program has the screen" : strerror(errno));
		exit(1);
	}
	// there may be none
	waxos_screen_mouse(screen, MOUSE_HELD);
}
void DG_DrawFrame(void) {
	static uint32_t out[DOOMGENERIC_RESX * DOOMGENERIC_RESY];
	// Doom has blue first
	for (int i = 0; i < DOOMGENERIC_RESX * DOOMGENERIC_RESY; i++) {
		uint32_t v = DG_ScreenBuffer[i];
		out[i] = v >> 16 & 0xff | v & 0xff00 | (v & 0xff) << 16;
	}
	waxos_screen_put(screen, out, 0, 0, DOOMGENERIC_RESX, DOOMGENERIC_RESY, DOOMGENERIC_RESX * 4);
	sound_fill();
}

// Doom's key for each of Linux's, by where it is on an American keyboard
static const unsigned char keys[128] = {
	0, KEY_ESCAPE, '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-', '=', KEY_BACKSPACE, KEY_TAB,
	'q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p', '[', ']', KEY_ENTER, KEY_FIRE, 'a', 's',
	'd', 'f', 'g', 'h', 'j', 'k', 'l', ';', '\'', '`', KEY_RSHIFT, '\\', 'z', 'x', 'c', 'v',
	'b', 'n', 'm', ',', '.', '/', KEY_RSHIFT, KEYP_MULTIPLY, KEY_LALT, KEY_USE, KEY_CAPSLOCK, KEY_F1, KEY_F2, KEY_F3, KEY_F4, KEY_F5,
	KEY_F6, KEY_F7, KEY_F8, KEY_F9, KEY_F10, KEY_NUMLOCK, KEY_SCRLCK, KEYP_7, KEYP_8, KEYP_9, KEYP_MINUS, KEYP_4, KEYP_5, KEYP_6, KEYP_PLUS, KEYP_1,
	KEYP_2, KEYP_3, KEYP_0, KEYP_PERIOD, 0, 0, 0, KEY_F11, KEY_F12, 0, 0, 0, 0, 0, 0, 0,
	KEYP_ENTER, KEY_FIRE, KEYP_DIVIDE, 0, KEY_RALT, 0, KEY_HOME, KEY_UPARROW, KEY_PGUP, KEY_LEFTARROW, KEY_RIGHTARROW, KEY_END, KEY_DOWNARROW, KEY_PGDN, KEY_INS, KEY_DEL,
	0, 0, 0, 0, 0, 0, 0, KEY_PAUSE,
};
// what the mouse did since Doom heard of it last. Its buttons are Doom's bits
static int mouse_x, mouse_y, wheel, buttons;
static boolean held;
// all gamepads are one to us
static int axes[8];
static boolean pad[16], cross[4];	// from PAD_BOTTOM & PAD_DUP on

// keys that a gamepad stands for, in menus
static unsigned char made[32];
static unsigned made_at, made_n;
static void tap(int key) {
	if (made_n - made_at < sizeof made) made[made_n++ % sizeof made] = key;
}
#define PAD(which) pad[(which) - PAD_BOTTOM]
#define FAR 10000	// a stick that's nearer to the middle does nothing

static void pad_button(int which, int on) {
	if (which >= PAD_BOTTOM && which < PAD_BOTTOM + 16) PAD(which) = on;
	else if (which >= PAD_DUP && which < PAD_DUP + 4) cross[which - PAD_DUP] = on;
	if (!on) return;
	if (which == PAD_START) tap(KEY_ESCAPE);
	else if (menuactive) switch (which) {
	case PAD_BOTTOM: tap(messageToPrint ? 'y' : KEY_ENTER); break;
	case PAD_RIGHT: tap(messageToPrint ? 'n' : KEY_BACKSPACE); break;
	case PAD_DUP: tap(KEY_UPARROW); break;
	case PAD_DDOWN: tap(KEY_DOWNARROW); break;
	case PAD_DLEFT: tap(KEY_LEFTARROW); break;
	case PAD_DRIGHT: tap(KEY_RIGHTARROW); break;
	}
	else if (which == PAD_SELECT) tap(KEY_TAB);
}
static int side(int axis) { return axes[axis] > FAR ? 1 : axes[axis] < -FAR ? -1 : 0; }
static void axis(int which, int value) {
	if (which >= 8) return;
	int was = side(which);
	axes[which] = value;
	int now = side(which);
	if (!menuactive || !now || now == was) return;
	if (which == AXIS_LY) tap(now < 0 ? KEY_UPARROW : KEY_DOWNARROW);
	if (which == AXIS_LX) tap(now < 0 ? KEY_LEFTARROW : KEY_RIGHTARROW);
}
// The mouse & gamepad, as they are now. Doom only knows the last it's told in each 1/35 s, so this is once in that
static void tell(void) {
	static int buttons_were;
	static event_t was;
	event_t e = { ev_mouse, buttons, mouse_x * 3, 0, 0 }, j = { ev_joystick, 0, 0, 0, 0 };
	// it would walk by that, which nobody wants
	if (menuactive) e.data3 = -mouse_y;
	else {
		int turn = axes[AXIS_RX];
		if (side(AXIS_RX)) e.data2 += (turn > 0 ? turn - FAR : turn + FAR) / 140;
		// weapons
		if (wheel >= 120 || wheel <= -120) {
			event_t w = e;
			w.data1 |= wheel < 0 ? 8 : 16;
			w.data2 = 0;
			D_PostEvent(&w);
			buttons_were = -1;
			wheel %= 120;
		}
		j.data1 = PAD(PAD_TRIGGER_R) | PAD(PAD_BOTTOM) << 3 | PAD(PAD_SHOULDER_L) << 4 | PAD(PAD_SHOULDER_R) << 5;
		if (PAD(PAD_TRIGGER_L) || abs(axes[AXIS_LX]) > 24000 || abs(axes[AXIS_LY]) > 24000) j.data1 |= 4;
		j.data2 = cross[3] - cross[2];
		j.data3 = cross[1] - cross[0] ? cross[1] - cross[0] : side(AXIS_LY);
		j.data4 = side(AXIS_LX);
	}
	if (e.data1 != buttons_were || e.data2 || e.data3) D_PostEvent(&e);
	buttons_were = e.data1;
	mouse_x = mouse_y = 0;
	if (j.data1 != was.data1 || j.data2 != was.data2 || j.data3 != was.data3 || j.data4 != was.data4) D_PostEvent(&j);
	was = j;
}

int DG_GetKey(int *pressed, unsigned char *key) {
	static struct waxos_event ev[32];
	static int n, at;
	// what each key gave when it went down, as that can be another letter than keys has
	static unsigned char down[128];
	// what went down since tell
	static unsigned char fresh[1024];
	static int tapped;
	for (;;) {
		if (tapped || made_at != made_n) {
			*key = made[made_at % sizeof made];
			*pressed = tapped = !tapped;
			if (!tapped) { made_at++; tell(); }
			return 1;
		}
		if (at == n) {
			struct pollfd p = { screen, POLLIN };
			at = n = 0;
			ssize_t got = poll(&p, 1, 0) == 1 ? read(screen, ev, sizeof ev) : 0;
			if (got <= 0) break;
			n = got / sizeof *ev;
		}
		struct waxos_event *e = &ev[at++];
		int which = e->code & 1023, button = e->code - 0x110;
		if (e->kind == EVENT_KEY || e->kind == EVENT_BUTTON || e->kind == EVENT_PADBUTTON) {
			// a short press would be over before Doom looks, so its end waits for the next time
			if (!e->value && fresh[which]) { at--; break; }
			fresh[which] = e->value == 1;
		}
		switch (e->kind) {
		case EVENT_TURN: mouse_x += e->code; mouse_y += e->value; continue;
		case EVENT_WHEEL: wheel += e->value; continue;
		case EVENT_BUTTON:
			// only while it's held. The two at the side do nothing
			if (button < 3) buttons = e->value && held ? buttons | 1 << button : buttons & ~(1 << button);
			continue;
		case EVENT_MOUSE:
			// the user let go of it, so it's time for a break. The next click holds it again
			if (held && e->code != MOUSE_HELD) {
				if (usergame && !menuactive) tap(KEY_ESCAPE);
				waxos_screen_mouse(screen, MOUSE_HELD);
			}
			held = e->code == MOUSE_HELD;
			continue;
		case EVENT_PADBUTTON: pad_button(PAD_WHICH(e->code), e->value); continue;
		case EVENT_AXIS: axis(PAD_WHICH(e->code), e->value); continue;
		}
		if (e->kind != EVENT_KEY || e->code >= 128 || e->value == 2) continue;
		*pressed = e->value;
		if (!e->value) *key = down[e->code];
		else {
			*key = keys[e->code];
			// a key for text is followed by that
			if (*key > ' ' && *key < 127 && at < n && ev[at].kind == EVENT_TEXT) {
				int c = ev[at].value;
				if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
				if (c > ' ' && c < 127) *key = c;
			}
			down[e->code] = *key;
		}
		if (!*key) continue;
		// Doom stops at this one till the next time
		if (!*pressed) tell();
		return 1;
	}
	memset(fresh, 0, sizeof fresh);
	tell();
	return 0;
}
void DG_SetWindowTitle(const char *title) { (void)title; }

// ---- the time

uint32_t DG_GetTicksMs(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
void DG_SleepMs(uint32_t ms) {
	struct timespec t = { ms / 1000, ms % 1000 * 1000000 };
	sound_fill();
	nanosleep(&t, 0);
}

// ---- sound. Effects & music are added up here, in stereo

#define RATE 44100
// how much is ready to be heard: 70 ms. Effects are late by that
#define ROOM 3072
#define VOICES 16
static int sound = -1;
static struct {
	const unsigned char *p;	// 8 bits, unsigned
	unsigned n, at, step;	// at & step are in 1 / 65536 of a sample. n is samples
	int left, right;
} voices[VOICES];
static boolean prefixed;

static opl3_chip chip;
static opl_callback_queue_t *queue;	// what the music does next, by when, in us of what was played
static uint64_t played, paused_for;
static int music_paused;
static short music[512 * 2];

// makes n frames of music, 512 at most
static void music_fill(int n) {
	for (int i = 0; i < n;) {
		int k = n - i;
		if (!music_paused && !OPL_Queue_IsEmpty(queue)) {
			uint64_t next = OPL_Queue_Peek(queue) + paused_for;
			uint64_t wait = next > played ? ((next - played) * RATE + OPL_SECOND - 1) / OPL_SECOND : 0;
			if (wait < k) k = wait;
		}
		if (k) OPL3_GenerateStream(&chip, music + i * 2, k);
		i += k;
		// what's left of a us isn't lost
		static unsigned part;
		part += k * 10000;
		played += part / (RATE / 100);
		if (music_paused) paused_for += part / (RATE / 100);
		part %= RATE / 100;
		while (!music_paused && !OPL_Queue_IsEmpty(queue) && OPL_Queue_Peek(queue) + paused_for <= played) {
			opl_callback_t f;
			void *data;
			if (!OPL_Queue_Pop(queue, &f, &data)) break;
			f(data);
		}
	}
}
// writes as much as there's room for
static void sound_fill(void) {
	static uint32_t last;
	static short out[512 * 2];
	struct waxos_sound_info in;
	uint32_t now = DG_GetTicksMs();
	if (sound < 0 || now - last < 5) return;
	last = now;
	if (waxos_sound_info(sound, &in)) return;
	int left = in.room - (int)(in.waiting + in.held);
	while (left >= 128) {
		int n = left > 512 ? 512 : left;
		if (queue) music_fill(n);
		for (int i = 0; i < n; i++) {
			int l = music[i * 2], r = music[i * 2 + 1];
			for (int v = 0; v < VOICES; v++) {
				if (!voices[v].p) continue;
				unsigned k = voices[v].at >> 16, part = voices[v].at >> 8 & 0xff;
				int a = voices[v].p[k] - 128, b = k + 1 < voices[v].n ? voices[v].p[k + 1] - 128 : 0;
				a = a * 256 + (b - a) * (int)part;
				l += a * voices[v].left >> 8;
				r += a * voices[v].right >> 8;
				voices[v].at += voices[v].step;
				if (voices[v].at >> 16 >= voices[v].n) voices[v].p = 0;
			}
			out[i * 2] = l > 32767 ? 32767 : l < -32768 ? -32768 : l;
			out[i * 2 + 1] = r > 32767 ? 32767 : r < -32768 ? -32768 : r;
		}
		if (write(sound, out, n * 4) != n * 4) return;
		left -= n;
	}
}

static boolean sound_open(void) {
	if (sound < 0) sound = waxos_sound(RATE, 2, ROOM, 0);
	if (sound < 0) fprintf(stderr, "doom: no sound: %s\n", strerror(errno));
	return sound >= 0;
}
static boolean sfx_init(boolean use_prefix) {
	prefixed = use_prefix;
	return sound_open();
}
static void sfx_shutdown(void) {
	if (sound >= 0) close(sound);
	sound = -1;
}
static int sfx_lump(sfxinfo_t *s) {
	char name[16];
	if (s->link) s = s->link;
	snprintf(name, sizeof name, "%s%s", prefixed ? "ds" : "", DEH_String(s->name));
	return W_GetNumForName(name);
}
static void sfx_params(int v, int vol, int sep) {
	if (v < 0 || v >= VOICES) return;
	voices[v].left = (254 - sep) * vol / 127;
	voices[v].right = sep * vol / 127;
}
static int sfx_start(sfxinfo_t *s, int v, int vol, int sep) {
	if (v < 0 || v >= VOICES) return -1;
	int size = W_LumpLength(s->lumpnum);
	const unsigned char *p = W_CacheLumpNum(s->lumpnum, PU_STATIC);
	unsigned rate, n;
	voices[v].p = 0;
	// 3, the rate, & how many samples follow. 16 at each end are only there for the first sound cards
	if (size < 8 || p[0] != 3 || p[1]) return -1;
	rate = p[2] | p[3] << 8;
	n = p[4] | p[5] << 8 | p[6] << 16 | (unsigned)p[7] << 24;
	if (n > size - 8 || n <= 48) return -1;
	voices[v].n = n - 32;
	voices[v].at = 0;
	voices[v].step = (rate << 16) / RATE;
	sfx_params(v, vol, sep);
	voices[v].p = p + 24;
	return v;
}
static void sfx_stop(int v) { if (v >= 0 && v < VOICES) voices[v].p = 0; }
static boolean sfx_playing(int v) { return v >= 0 && v < VOICES && voices[v].p; }

static snddevice_t devices[] = { SNDDEVICE_SB };
sound_module_t DG_sound_module = {
	devices, 1, sfx_init, sfx_shutdown, sfx_lump, sound_fill, sfx_params, sfx_start, sfx_stop, sfx_playing, 0,
};
// i_sound.c keeps these for SDL
int use_libsamplerate;
float libsamplerate_scale;

// What i_oplmusic.c wants of the chip. It's played by the same thread, so there's nothing to lock

opl_init_result_t OPL_Init(unsigned port) {
	(void)port;
	if (!sound_open()) return OPL_INIT_NONE;
	OPL3_Reset(&chip, RATE);
	queue = OPL_Queue_Create();
	return OPL_INIT_OPL2;
}
void OPL_Shutdown(void) {
	OPL_Queue_Destroy(queue);
	queue = 0;
	memset(music, 0, sizeof music);
}
void OPL_SetSampleRate(unsigned rate) { (void)rate; }
void OPL_WriteRegister(int reg, int value) { OPL3_WriteRegBuffered(&chip, reg, value); }
void OPL_InitRegisters(int opl3) {
	(void)opl3;
	// all else is 0 already
	for (int r = 0; r <= OPL_NUM_OPERATORS; r++) OPL_WriteRegister(OPL_REGS_LEVEL + r, 0x3f);
	OPL_WriteRegister(OPL_REG_WAVEFORM_ENABLE, 0x20);
	OPL_WriteRegister(OPL_REG_FM_MODE, 0x40);
}
void OPL_SetCallback(uint64_t us, opl_callback_t f, void *data) { OPL_Queue_Push(queue, f, data, played - paused_for + us); }
void OPL_AdjustCallbacks(float factor) { OPL_Queue_AdjustCallbacks(queue, played - paused_for, factor); }
void OPL_ClearCallbacks(void) { OPL_Queue_Clear(queue); }
void OPL_Lock(void) {}
void OPL_Unlock(void) {}
void OPL_SetPaused(int on) { music_paused = on; }

int main(int argc, char **argv) {
	char *args[argc + 3];
	int n = 0;
	args[n++] = argv[0];
	args[n++] = "-iwad";
	args[n++] = "/doom/freedoom1.wad";
	for (int i = 1; i < argc; i++) args[n++] = argv[i];
	// where it saves games
	chdir("/var");
	// the bits tell uses. Doom's own settings file can say otherwise
	mousebprevweapon = 3;
	mousebnextweapon = 4;
	joybprevweapon = 4;
	joybnextweapon = 5;
	doomgeneric_Create(n, args);
	for (;;) doomgeneric_Tick();
}
