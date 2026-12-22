# awk, as wawk & awk, & wa, the assembler that .wa files are built with
needs=base
wa='boot/wa.w0 bin/wa'
build() {
	cp "$root/bin/wawk" "$root/bin/awk"
	cp boot/wa.w0 "$root/src/wawk/"
}
