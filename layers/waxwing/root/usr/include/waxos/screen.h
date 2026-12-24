// The screen, its keys, the mouse & gamepads. POSIX has none of these. All give -1 & set errno when it can't be done
#ifndef _WAXOS_SCREEN_H
#define _WAXOS_SCREEN_H

// Opens it, w by h pixels, & gives a fd. The host makes the picture larger to fit. flags: O_NONBLOCK, O_CLOEXEC & O_CLOFORK, from <fcntl.h>.
// EBUSY: another program has it. ENODEV: there's none. EACCES: this runs in a box without it
int waxos_screen(int w, int h, int flags);

// Shows the w by h pixels at p, with their first at x, y. There are stride bytes from one row to the next.
// A pixel is 4 bytes: red, green, blue, & one that means nothing. It waits till the last picture was shown, & so does poll to write
int waxos_screen_put(int fd, const void *p, int x, int y, int w, int h, int stride);

// hz: how often a second it shows a picture. 0 for what isn't known
struct waxos_screen_info { int w, h, window_w, window_h, hz, input, pad[2]; };
#define INPUT_KEYS 1	// in input
#define INPUT_MOUSE 2
#define INPUT_PADS 4
int waxos_screen_info(int fd, struct waxos_screen_info *);

// How the mouse is wanted. It's seen at first. An EVENT_MOUSE says once it is so: a browser only lets it be held after a click, which the program
// doesn't hear of. The user can let go of it at any time, & then it's seen until this is called again. ENODEV: there's none
#define MOUSE_SEEN 0
#define MOUSE_HIDDEN 1	// as seen, but the program draws its own arrow
#define MOUSE_HELD 2	// it has no place, only how far it went
int waxos_screen_mouse(int fd, int how);

// What read gives, as many as there's room for. ms is the low 32 bits of a clock.
// What's down gets its "up", & a stick its 0, also when the user goes elsewhere
struct waxos_event { int kind, code, value; unsigned ms; };
#define EVENT_KEY 1	// code is Linux's number for the key, & value 1 down, 0 up or 2 repeated
#define EVENT_TEXT 2	// value is a character. It comes right after its key
#define EVENT_MOVE 3	// the mouse is at x = code, y = value. They're outside the picture only while a button is down
#define EVENT_TURN 4	// it went code to the right & value down, while it's held
#define EVENT_BUTTON 5	// code is 0x110 left, 0x111 right, 0x112 middle, 0x113 & 0x114 at the side, & value 1 down or 0 up
#define EVENT_WHEEL 6	// code to the right & value down. 120 is a notch, & there can be parts of one
#define EVENT_DRAW 8	// all has to be drawn again
#define EVENT_MOUSE 9	// code is how the mouse is now: MOUSE_
// for the rest PAD_OF(code) is which gamepad, 0 to 3
#define EVENT_PAD 10	// value is 1 when it's there, 0 when it's gone
#define EVENT_PADBUTTON 11	// PAD_WHICH(code) is a PAD_ below, by its place, & value 1 down or 0 up
#define EVENT_AXIS 12	// PAD_WHICH(code) is an AXIS_, & value -32767 to 32767. Right & down are more than 0. A stick at rest isn't quite at 0
#define PAD_OF(code) ((code) >> 16)
#define PAD_WHICH(code) ((code) & 0xffff)

#define PAD_BOTTOM 0x130	// the four at the right hand
#define PAD_RIGHT 0x131
#define PAD_TOP 0x133
#define PAD_LEFT 0x134
#define PAD_SHOULDER_L 0x136
#define PAD_SHOULDER_R 0x137
#define PAD_TRIGGER_L 0x138
#define PAD_TRIGGER_R 0x139
#define PAD_SELECT 0x13a
#define PAD_START 0x13b
#define PAD_LOGO 0x13c
#define PAD_STICK_L 0x13d	// a stick that's pressed
#define PAD_STICK_R 0x13e
#define PAD_DUP 0x220	// the four at the left hand
#define PAD_DDOWN 0x221
#define PAD_DLEFT 0x222
#define PAD_DRIGHT 0x223

#define AXIS_LX 0
#define AXIS_LY 1
#define AXIS_LT 2	// triggers, from 0
#define AXIS_RX 3
#define AXIS_RY 4
#define AXIS_RT 5

#endif
