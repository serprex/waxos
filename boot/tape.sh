# What run.sh & k1.sh both need to start waxos: . boot/tape.sh, from the top dir

# seed_of CPU: writes the seed. hex could, but a shell can do it too, & then nothing has to be there before
seed_of() {
	printf "$(printf '\\%03o' $(tr -cd '0-9:;<=>?' <boot/seed/$1/seed.hex | tr ':;<=>?' abcdef | sed 's/../0x& /g'))"
}
# texts_of CPU SEEDCPU: the tape up to the kernel's commands: each text is for what the one before it made
texts_of() {
	for f in boot/hex.hex boot/h1.hex boot/w0.h1; do cat $f; printf '\0'; done
	# a JS engine runs wasm by itself
	[ $2 = js ] || { cat boot/seed/k0.w0 boot/seed/$2/k0.w0; printf '\0\0'; }
	cat boot/wa.w0
	printf '\0src/waxos/kernel/%s/main.wa\0' $1
}
# word TEXT: as a word of the kernel's commands
word() { printf '%s' "$1" | sed 's/[^A-Za-z0-9_./-]/\\&/g'; }
# quoted ARG ..: as one command
quoted() {
	for a in "$@"; do printf '%s\n' "$a" | sed "s/'/'\\\\''/g; 1s/^/'/; \$s/\$/' /" | awk 'NR > 1 { print "" } { printf "%s", $0 }'; done
}
# kernel_in DIR: copies the kernel's source there, which the seed builds it from
kernel_in() {
	mkdir -p "$1/src/waxos/boot"
	cp -R kernel jit os "$1/src/waxos/"
	cp boot/wa.w0 "$1/src/waxos/boot/"
}
# files_of LAYER: out/waxos/LAYER/files.tar, with the kernel's source & the root build.sh made
files_of() {
	rm -rf "out/waxos/$1/k1"
	kernel_in "out/waxos/$1/k1"
	tar --format=ustar -cf "out/waxos/$1/files.tar" -C "$PWD/out/waxos/$1/k1" src -C "$PWD/out/waxos/$1/root" .
	rm -r "out/waxos/$1/k1"
}
