# What run.sh & k1.sh both need to start waxos: . boot/tape.sh, from the top dir
. boot/host.sh

# seed_of CPU: writes the seed. hex could, but a shell can do it too, & then nothing has to be there before
seed_of() {
	printf "$(printf '\\%03o' $(tr -cd '0-9:;<=>?' <boot/seed/$1/seed.hex | tr ':;<=>?' abcdef | sed 's/../0x& /g'))"
}
# main_of CPU: the file k1 is built from. COVER=1 has one with marks, for linux: see cover/run.sh
main_of() { if [ -n "$COVER" ] && [ $1 = linux ]; then echo cover/main.wa; else echo kernel/$1/main.wa; fi; }
# wa_of CPU: wa's source. With COVER=1 it's a wa that can add marks
wa_of() { [ -z "$COVER" ] || [ $1 != linux ] || echo 'const COVER 1'; cat boot/wa.w0; }
# texts_of CPU SEEDCPU [MAIN]: the tape up to the kernel's commands: each text is for what the one before it made. MAIN is main_of's if not given
texts_of() {
	for f in boot/hex.hex boot/h1.hex boot/w0.h1; do cat $f; printf '\0'; done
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
	cp cover/*.wa "$1/src/waxos/cover/"
}
# files_of LAYER: out/waxos/LAYER/files.tar, with the kernel's source & the root build.sh made
files_of() {
	rm -rf "out/waxos/$1/k1"
	kernel_in "out/waxos/$1/k1"
	tar --format=ustar -cf "out/waxos/$1/files.tar" -C "$PWD/out/waxos/$1/k1" src -C "$PWD/out/waxos/$1/root" .
	rm -r "out/waxos/$1/k1"
}
