# the utilities of POSIX.1-2024, see plans/POSIX.md
needs='base wash wawk'
init='sh -i'
# re.wasm has the regexes, a plugin for the tools. retest tries it for test/re.sh, wasitest tries WASI calls for test/wasi.sh, badcall wrong ones
wa='
layers/posix/plug/re.wa lib/re.wasm
layers/posix/test/retest.wa test/retest
layers/posix/test/wasitest.wa test/wasitest
layers/posix/test/badcall.wa test/badcall
'
build() {
	# [ is test, wanting a ] at the end
	cp "$root/bin/test" "$root/bin/["
	# the tests, to run once there's a sh: sh /test/run.sh
	mkdir -p "$root/test"
	cp layers/posix/test/*.sh "$root/test/"
	# awk tools: awk/NAME, with each "#include FILE" line replaced by awk/lib/FILE
	for f in layers/posix/awk/*; do
		[ -f "$f" ] || continue
		awk -v lib=layers/posix/awk/lib '/^#include /{ f = lib "/" $2; while ((getline l < f) > 0) print l; close(f); next } 1' "$f" >"$root/bin/${f##*/}"
	done
}
