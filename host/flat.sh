#!/bin/sh
# Builds the flat waxhost image the kernel runs: the raw program, linked at a
# fixed address (kernel/src/image.rs has the same LOAD).
#   host/flat.sh OUT      from the top dir, after cargo built libwaxhost.a
# The program is host/crt.S, libwaxhost.a & musl's static libc, linked by
# host/flat.ld.
set -e
out=$1
a=target/x86_64-unknown-linux-musl/release
lib=$a/libwaxhost.a
[ -f "$lib" ] || { echo "flat.sh: no $lib; run cargo build -p waxhost first" >&2; exit 1; }
# musl's static libc & libunwind come with the Rust toolchain's musl target
sys=$(rustc --print sysroot)
self=$sys/lib/rustlib/x86_64-unknown-linux-musl/lib/self-contained
t=${TMPDIR:-/tmp}/waxhost.$$
trap 'rm -f "$t.elf"' EXIT
cc -nostdlib -static -no-pie -Wl,--no-dynamic-linker -Wl,--gc-sections \
	-Wl,--build-id=none -Wl,--no-warn-rwx-segments -Wl,--start-group -Wl,-T host/flat.ld \
	-Wl,--oformat=elf64-x86-64 -Wl,-o "$t.elf" host/crt.S "$lib" "$self/libc.a" "$self/libunwind.a" -Wl,--end-group
objcopy -O binary "$t.elf" "$out"
