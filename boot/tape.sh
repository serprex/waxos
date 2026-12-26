# What run.sh & k1.sh both need to start waxos: . boot/tape.sh, from the top dir
. boot/host.sh

# seed_of CPU: writes the seed. h0 could, but a shell can do it too, & then nothing has to be there before
seed_of() {
	printf "$(printf '\\%03o' $(tr -cd '0-9:;<=>?' <boot/seed/$1/seed.h0 | tr ':;<=>?' abcdef | sed 's/../0x& /g'))"
}
# main_of CPU: the file k1 is built from. COVER=CPU has that one with marks: see cover/run.sh
main_of() { if [ "$COVER" = $1 ]; then echo cover/main/$1.wa; else echo kernel/$1/main.wa; fi; }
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
# kernel_in DIR: copies the kernel's source there, which the seed builds it from
kernel_in() {
	mkdir -p "$1/src/waxos/boot" "$1/src/waxos/cover"
	cp -R kernel jit os "$1/src/waxos/"
	cp boot/wa.w0 "$1/src/waxos/boot/"
	cp -R cover/*.wa cover/main cover/compiler "$1/src/waxos/cover/"
}
# files_of LAYER: out/waxos/LAYER/files.tar, with the kernel's source & the root build.sh made
files_of() {
	rm -rf "out/waxos/$1/k1"
	kernel_in "out/waxos/$1/k1"
	tar --format=ustar -cf "out/waxos/$1/files.tar" -C "$PWD/out/waxos/$1/k1" src -C "$PWD/out/waxos/$1/root" .
	rm -r "out/waxos/$1/k1"
}
# inner_of DIR TAPE [COMMANDS]: the tape of a waxos on Linux whose only program is another, see boot/seed/waxos/seed.wa. TAPE is that one's, with only the
# commands & the tar. DIR has seed, k1.wasm & wa.wasm. Both are whole paths. COMMANDS are more for the one outside, each with a newline
inner_of() {
	texts_of linux x86 "$(main_of linux)"
	cat <<EOF
real $(word "$1") /in
real $(word "$(dirname "$2")") /tape
${3}terminal
EOF
	quoted /in/seed -m "${MEMORY:-1024}" /in/k1.wasm /in/wa.wasm "/tape/${2##*/}"
	printf '\0'
	tar --format=ustar -cf - kernel/*.wa kernel/*/*.wa jit/*.wa jit/*/*.wa os/*.wa boot/wa.w0 cover/*.wa cover/*/*.wa
}
