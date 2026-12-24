#!/bin/sh
# Builds the web page, in out/web/LAYER/site, LAYER being the first. Needs no QEMU
#   js/build.sh LAYER ..    more than one gives the page a menu. The first is the default
set -e
cd "$(dirname "$0")/.."
sh ./build.sh "$@"
site=out/web/$1/site
rm -rf "$site"
mkdir -p "$site"
# all but node.js & real.js, which are for node
for f in index.html page.js term.js sw.js boot.js worker.js kernel.js os.js proc.js; do cp js/$f "$site/"; done
sh boot/k1.sh wa os/alone.wa "$site/os.wasm"
for l in "$@"; do tar --format=ustar -C "out/waxos/$l/root" -czf "$site/$l.tar.gz" .; done
# what the menu has
printf '%s\n' "$@" >"$site/layers"
echo "$site: serve it with any web server, as python3 -m http.server -d $site"
