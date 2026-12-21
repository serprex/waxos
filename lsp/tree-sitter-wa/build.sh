#!/bin/sh
# Builds parser/wa.wasm with waxos's own c17. Needs lua, & a root made by: ./run.sh -l posix-c-dev -n
#   build.sh       from src/
#   build.sh -g    first makes src/parser.c from grammar.js, as is done when there is none. Only this needs the
#                  tree-sitter tool, 0.26 or later: on PATH, or where TREE_SITTER says
# This dir is also a maki package. To install it:
#   ln -s "$PWD" ~/.local/share/maki/site/pack/local/start/maki-wa
set -e
cd "$(dirname "$0")"
if [ "$1" = -g ] || [ ! -f src/parser.c ]; then "${TREE_SITTER:-tree-sitter}" generate --js-runtime native; fi
top=$(cd ../.. && pwd)
root=$top/target/waxos/posix-c-dev/root
obj=$(mktemp)
trap 'rm -f "$obj"' EXIT
WAXBIN=$root/bin C17ROOT=$root PATH=/bin "$top/target/x86_64-unknown-linux-musl/release/waxhost" \
	c17 -c -I src -o "$obj" src/wa.c
mkdir -p parser
lua dylink.lua "$obj" parser/wa.wasm
