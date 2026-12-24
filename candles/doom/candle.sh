# Doom, with the levels of Freedoom's first phase. Its screen, keys, mouse, gamepad & sound are in waxos.c
#   doom                  arrows to move, ctrl to shoot, space to open doors, shift to run & escape for the menu
#     mouse     click the picture first. It turns, shoots with the left button, & the wheel picks a weapon. Escape lets go of it & opens the menu
#     gamepad   left stick to walk, right to turn, right trigger to shoot, the lower button to open doors, shoulders pick a weapon,
#               select has the map & start the menu. To name a saved game takes a keyboard
#   doom -warp 1 3        starts at episode 1, map 3. Others are at https://doomwiki.org/wiki/Source_port_parameters
#   doom -timedemo demo1  plays a demo as fast as the screen takes it, & says how long that took
# Saved games are in its own root, so they're gone when it's added again. The music is played by the OPL chip of Chocolate Doom
commit=e257a09527062bfb986b6e5e0780839b6cbd5b71
version=0.13.0
source="https://github.com/ozkl/doomgeneric/archive/$commit.tar.gz 26f8f60daa6c6e4d3c01e5eac9fb700d592dede803d13ac848154ff356b2a2e7
https://github.com/chocolate-doom/chocolate-doom/archive/refs/tags/chocolate-doom-3.1.0.tar.gz f2c64843dcec312032b180c3b2f34b4cb26c4dcdaa7375a1601a3b1df11ef84d
https://github.com/freedoom/freedoom/releases/download/v$version/freedoom-$version.zip 3f9b264f3e3ce503b4fb7f6bdcb1f419d93c7b546f4df3e874dd878db9688f59"
# sqlite reads the zip
tools='waxwing sqlite'
wants='screen sound'
run=doom
build() {
	d=doomgeneric-$commit/doomgeneric c=chocolate-doom-chocolate-doom-3.1.0
	mkdir music
	cp $c/opl/opl.h $c/opl/opl3.[ch] $c/opl/opl_queue.[ch] $c/src/midifile.h music/
	# doomgeneric's headers are older than these two files. In a MIDI file the header is 14 bytes, which C makes 16
	sed 's/^const music_module_t music_opl_module/music_module_t DG_music_module/; s/^const static snddevice_t/static snddevice_t/
		s/M_remove(/remove(/' $c/src/i_oplmusic.c >music/i_oplmusic.c
	sed 's/M_fopen(/fopen(/; s/"i_swap.h"/<endian.h>/; s/SDL_SwapBE32(/be32toh(/; s/SDL_SwapBE16(/be16toh(/;
		s/I_Realloc(/realloc(/; s/sizeof(midi_header_t)/14/' $c/src/midifile.c >music/midifile.c
	# wasm calls a func only as what it is, & this one gives something
	sed 's/(atexit_func_t) G_CheckDemoStatus/quit_demo/; s/^void D_DoomMain (void)$/static void quit_demo(void) { G_CheckDemoStatus(); }\
&/' $d/d_main.c >d_main.c
	mv d_main.c $d/
	# all but the files for other systems
	set -- $(ls $d/*.c | grep -Ev '/(doomgeneric_|i_sdl|i_allegro|i_cdmus|icon|gusconf)')
	c17 -I include -I $d -I music -D FEATURE_SOUND -D DOOMGENERIC_RESX=320 -D DOOMGENERIC_RESY=200 \
		-D 'PACKED_STRUCT(...)=struct __VA_ARGS__' -D opl_driver_ver_t=int -D opl_doom1_1_666=0 -D opl_doom2_1_666=1 -D opl_doom_1_9=2 \
		-o "$root/bin/doom" waxos.c music/*.c "$@" -l m
	mkdir "$root/doom"
	for f in freedoom1.wad COPYING.txt; do
		sqlite3 :memory: "select writefile('$f', data) from zipfile('freedoom-$version.zip') where name = 'freedoom-$version/$f'" >/dev/null
		mv $f "$root/doom/"
	done
	cp doomgeneric-$commit/LICENSE "$root/doom/"
}
