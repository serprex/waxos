# the utilities of POSIX.1-2024
needs='base wash wawk'
init='sh /lib/boot.sh sh -i'
# re.wasm has the regexes, a plugin for the tools
wa='
layers/posix/plug/re.wa lib/re.wasm
layers/posix/lib/session.wa lib/session
'
build() {
	# [ is test, wanting a ] at the end
	cp "$root/bin/test" "$root/bin/["
	# what awk tools include
	cp layers/posix/lib/*.awk layers/posix/lib/atrun.sh layers/posix/lib/boot.sh "$root/lib/"
}
