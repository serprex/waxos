# awk: /lib/wawk.wasm from the wawk submodule, & the shim that runs it as wawk & awk
needs=base
wa='wawk/rt/main.wa lib/wawk.wasm'
build() {
	mkdir -p "$root/src/wawk/rt"
	cp wawk/rt/* "$root/src/wawk/rt/"
	# awk is another name for the shim
	cp "$root/bin/wawk" "$root/bin/awk"
}
