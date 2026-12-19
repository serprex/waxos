#!/bin/sh
# Builds the web page, in target/web/LAYER/site, LAYER being the first. Needs no QEMU, & posix no cargo
#   web/build.sh [-b] LAYER ..    more than one gives the page a menu. The first is the default
#   -b                            as build.sh has it
set -e
cd "$(dirname "$0")/.."
boot=
[ "$1" != -b ] || { boot=-b; shift; }
sh ./build.sh $boot "$@"
site=target/web/$1/site
rm -rf "$site"
mkdir -p "$site"
# all but node.js, which is for the tests
for f in index.html page.js sw.js boot.js worker.js kernel.js fs.js proc.js; do cp web/$f "$site/"; done
for l in "$@"; do tar --format=ustar -C "target/waxos/$l/root" -czf "$site/$l.tar.gz" .; done
# what the menu has
printf '%s\n' "$@" >"$site/layers"
echo "$site: serve it with any web server, as python3 -m http.server -d $site"
