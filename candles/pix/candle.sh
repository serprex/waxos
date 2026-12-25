# pix shows PNG & JPEG pictures on the screen
#   pix FILE ..         right & left, or space & backspace, go to the next & last. + & - or the wheel zoom, 1 shows its own pixels & 0 fits it
#                       to the screen. Drag to move it, & q or escape quits
version=1
tools='waxwing zlib libpng libjpeg'
wants='cwd screen'
build() {
	c17 -D _POSIX_C_SOURCE=202405 -o "$root/bin/pix" pix.c -l png -l jpeg -l z -l m
}
