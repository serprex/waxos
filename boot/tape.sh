# What run.sh & k1.sh both need to start waxos: . boot/tape.sh, from the top dir
. boot/host.sh

# from_hex FILE: writes what h0 would
from_hex() {
	printf "$(printf '\\%03o' $(tr -cd '0-9:;<=>?' <"$1" | tr ':;<=>?' abcdef | sed 's/../0x& /g'))"
}
# seed_of CPU: writes the seed. h0 could, but a shell can do it too, & then nothing has to be there before
seed_of() { from_hex boot/seed/$1/seed.h0; }
# uefi_dir DIR TAPE: what a disk needs to start waxos on UEFI
uefi_dir() {
	mkdir -p "$1/EFI/BOOT"
	from_hex boot/seed/x86/uefi.h0 >"$1/EFI/BOOT/BOOTX64.EFI"
	cp "$2" "$1/tape"
}
# main_of CPU: the file k1 is built from. COVER=CPU has that one with marks: see cover/run.sh
main_of() { if [ "$COVER" = $1 ]; then echo cover/main/$1.wa; else echo kernel/$1/main.wa; fi; }
# shake_of CPU: the same, for a k1 that has the command shake. The one with marks has it too
shake_of() { if [ "$COVER" = $1 ]; then main_of $1; else echo kernel/shake/$1.wa; fi; }
# wa_of CPU: wa's source. With COVER=CPU it's a wa that can add marks
wa_of() { [ "$COVER" != $1 ] || echo 'const COVER 1'; cat boot/wa.w0; }
# texts_of CPU SEEDCPU [MAIN]: the tape up to the kernel's commands: each text is for what the one before it made. MAIN is main_of's if not given
texts_of() {
	for f in boot/h0.h0 boot/h1.h0 boot/w0.h1; do cat $f; printf '\0'; done
	# a JS engine runs wasm by itself
	[ $2 = js ] || { cat boot/seed/k0.w0 boot/seed/$2/k0.w0; printf '\0\0'; }
	wa_of $1
	printf '\0%s\0' "${3:-src/waxos/$(main_of $1)}"
}
# os_of [LAYER]: the first of the kernel's commands, which says what layers it takes os from: those of a root, or os
os_of() { echo "os $(if [ -n "$1" ]; then cat "out/waxos/$1/layers"; else echo os; fi)"; }
# the least k1 is made from, with layers/os: patterns, so it goes without quotes
kernel_src='kernel/*.wa kernel/*/*.wa jit/*.wa jit/*/*.wa layers/os/*.wa layers/os/layer layers/base/*.wa boot/wa.w0 boot/k1build.wa cover/*.wa cover/*/*.wa'
# kernel_in DIR [LAYER]: copies the kernel's source there, which the seed builds it from, & what it makes os from: its source, & the layer files that
# lead to it, of a root's layers or only layers/os
# in a subshell, as callers have an l & a d too
kernel_in() (
	mkdir -p "$1/src/waxos/boot" "$1/src/waxos/cover"
	cp -R kernel jit "$1/src/waxos/"
	cp boot/wa.w0 boot/k1build.wa "$1/src/waxos/boot/"
	cp -R cover/*.wa cover/main cover/compiler "$1/src/waxos/cover/"
	# k1build includes some of it
	mkdir -p "$1/src/waxos/layers/base"
	cp layers/base/*.wa "$1/src/waxos/layers/base/"
	# k1 itself includes the layout.wa of layers/os, whatever os it's for
	for l in os ${2:+$(sed -n 's/^layer //p' "out/waxos/$2/steps")}; do
		d=layers/$l
		mkdir -p "$1/src/waxos/$d"
		if grep -q '^os ' $d/layer; then cp -R $d/. "$1/src/waxos/$d/"
		else cp $d/layer "$1/src/waxos/$d/"; fi
	done
)
# files_of LAYER: out/waxos/LAYER/files.tar, with the kernel's source & the root build.sh made
files_of() {
	rm -rf "out/waxos/$1/k1"
	kernel_in "out/waxos/$1/k1" "$1"
	tar --format=ustar -cf "out/waxos/$1/files.tar" -C "$PWD/out/waxos/$1/k1" src -C "$PWD/out/waxos/$1/root" .
	rm -r "out/waxos/$1/k1"
}
# inner_of DIR TAPE [COMMANDS]: the tape of a waxos on Linux whose only program is another, see boot/seed/waxos/seed.wa. TAPE is that one's, with only the
# commands & the tar. DIR has seed, k1.wasm & wa.wasm. Both are whole paths. COMMANDS are more for the one outside, each with a newline
inner_of() {
	texts_of linux x86 "$(main_of linux)"
	os_of
	cat <<EOF
real $(word "$1") /in
real $(word "$(dirname "$2")") /tape
${3}terminal
EOF
	quoted /in/seed -m "${MEMORY:-1024}" /in/k1.wasm /in/wa.wasm "/tape/${2##*/}"
	printf '\0'
	tar --format=ustar -cf - $kernel_src
}
