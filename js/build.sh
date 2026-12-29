#!/bin/sh
# Builds the web page, in out/web/LAYER/site, LAYER being the first. Needs no QEMU
#   js/build.sh LAYER ..    more than one gives the page a menu. The first is the default
# It also leaves what CPU=wasm ./run.sh -q -l LAYER runs
set -e
cd "$(dirname "$0")/.."
. boot/tape.sh
./build.sh "$@"
site=out/web/$1/site
rm -rf "$site"
mkdir -p "$site"
# the other files here are for node
cp js/index.html js/page.js js/term.js js/screen.js js/mouse.js js/pad.js js/sound.js js/boot.js boot/seed/js/seed.js "$site/"
for l in "$@"; do
	files_of "$l"
	{ texts_of wasm js; os_of "$l"; printf '\0'; cat "out/waxos/$l/files.tar"; } >"out/waxos/$l/tape-wasm"
	# LAYER/test has a / in it
	mkdir -p "$(dirname "$site/$l")"
	gzip -c "out/waxos/$l/tape-wasm" >"$site/$l.tape.gz"
done
# what the menu has
printf '%s\n' "$@" >"$site/layers"
echo "$site: serve it with any web server, as python3 -m http.server -d $site"
