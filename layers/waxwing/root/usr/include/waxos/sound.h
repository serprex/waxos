// Sound. POSIX has none. All give -1 & set errno when it can't be done
#ifndef _WAXOS_SOUND_H
#define _WAXOS_SOUND_H

// Opens it, & gives a fd. write takes samples: 16 bits, signed, little endian, left before right with 2 channels. rate is 8000 to 48000.
// room is how many frames can wait, up to a second of them. A frame is a sample for each channel. When there's no room write waits.
// poll to write says when a quarter is free, fsync waits till all was played, & close drops what wasn't.
// flags: O_NONBLOCK, O_CLOEXEC & O_CLOFORK, from <fcntl.h>.
// EBUSY: too many are open. ENODEV: there's none. EACCES: this runs in a box without it
int waxos_sound(int rate, int channels, int room, int flags);

// In frames. silent: how many were due when there was nothing. held: how many the host has & didn't play yet
struct waxos_sound_info { int rate, channels, room; unsigned waiting, played, silent, held; int pad; };
int waxos_sound_info(int fd, struct waxos_sound_info *);
// With on 0 it's silent, & goes on where it was with 1
int waxos_sound_go(int fd, int on);

#endif
