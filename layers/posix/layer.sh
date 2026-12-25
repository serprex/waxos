# the utilities of POSIX.1-2024
needs='base wash wawk'
init='sh /lib/boot.sh sh -i'
# re.wasm has the regexes, a plugin for the tools. retest tries it for test/re.sh, wasitest tries WASI calls for test/wasi.sh, badcall wrong ones
wa='
layers/posix/plug/re.wa lib/re.wasm
layers/posix/lib/session.wa lib/session
layers/posix/test/retest.wa test/retest
layers/posix/test/wasitest.wa test/wasitest
layers/posix/test/badcall.wa test/badcall
'
build() {
	# [ is test, wanting a ] at the end
	cp "$root/bin/test" "$root/bin/["
	# what awk tools include
	cp layers/posix/lib/*.awk layers/posix/lib/atrun.sh layers/posix/lib/boot.sh "$root/lib/"
	# the tests, to run once there's a sh: sh /test/run.sh
	mkdir -p "$root/test"
	cp layers/posix/test/*.sh "$root/test/"
}
