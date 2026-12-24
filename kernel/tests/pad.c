// For dev.sh, on Linux: makes a gamepad as Linux's driver for Xbox pads does, & says where it is. Each line of stdin is an event: type, code, value
#include <dirent.h>
#include <fcntl.h>
#include <linux/uinput.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

int main(void) {
	static const int keys[] = { 0x130, 0x131, 0x133, 0x134, 0x136, 0x137, 0x13a, 0x13b, 0x13c, 0x13d, 0x13e };
	static const struct { int code, min, max; } axes[] = {
		{ 0, -32768, 32767 }, { 1, -32768, 32767 }, { 2, 0, 255 }, { 3, -32768, 32767 }, { 4, -32768, 32767 }, { 5, 0, 255 }, { 16, -1, 1 }, { 17, -1, 1 },
	};
	struct uinput_setup s = { .id = { BUS_USB, 0x045e, 0x028e, 1 }, .name = "waxos test pad" };
	char name[64], path[128];
	int fd = open("/dev/uinput", O_WRONLY);
	if (fd < 0) return perror("/dev/uinput"), 1;
	ioctl(fd, UI_SET_EVBIT, EV_KEY);
	ioctl(fd, UI_SET_EVBIT, EV_ABS);
	for (unsigned i = 0; i < sizeof keys / sizeof *keys; i++) ioctl(fd, UI_SET_KEYBIT, keys[i]);
	for (unsigned i = 0; i < sizeof axes / sizeof *axes; i++) {
		struct uinput_abs_setup a = { .code = axes[i].code, .absinfo = { .minimum = axes[i].min, .maximum = axes[i].max } };
		if (ioctl(fd, UI_ABS_SETUP, &a)) return perror("axis"), 1;
	}
	if (ioctl(fd, UI_DEV_SETUP, &s) || ioctl(fd, UI_DEV_CREATE) || ioctl(fd, UI_GET_SYSNAME(sizeof name), name) < 0) return perror("pad"), 1;
	snprintf(path, sizeof path, "/sys/devices/virtual/input/%s", name);
	DIR *d = opendir(path);
	if (!d) return perror(path), 1;
	for (struct dirent *e; (e = readdir(d));) if (!strncmp(e->d_name, "event", 5)) printf("/dev/input/%s\n", e->d_name);
	fflush(stdout);
	struct input_event e[2] = { 0 };
	int type, code;
	while (scanf("%d %d %d", &type, &code, &e[0].value) == 3) {
		e[0].type = type;
		e[0].code = code;
		if (write(fd, e, sizeof e) != sizeof e) return perror("write"), 1;
	}
	return 0;
}
