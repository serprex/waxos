# POSIX's User Portability Utilities option: ex & vi, man, more, talk, & fc, jobs, fg & bg, which are a plugin for sh
needs=posix
init='sh -i'
wa='
layers/posix-upe/plug/sh.wa lib/sh/upe.wasm
'
build() {
	# vi is ex, by its name
	cp "$root/bin/ex" "$root/bin/vi"
	mkdir -p "$root/test"
	cp layers/posix-upe/test/*.sh "$root/test/"
}
