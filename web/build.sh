#!/bin/sh
# Builds the web page, in target/web/LAYER/site, LAYER being the first. Needs no QEMU
#   web/build.sh LAYER ..    more than one gives the page a menu. The first is the default
set -e
cd "$(dirname "$0")/.."
sh ./build.sh "$@"
site=target/web/$1/site
rm -rf "$site"
mkdir -p "$site"
# all but node.js, which is for the tests
for f in index.html page.js term.js sw.js boot.js worker.js kernel.js fs.js proc.js; do cp web/$f "$site/"; done
for l in "$@"; do tar --format=ustar -C "target/waxos/$l/root" -czf "$site/$l.tar.gz" .; done
# what the menu has
printf '%s\n' "$@" >"$site/layers"
echo "$site: serve it with any web server, as python3 -m http.server -d $site"
