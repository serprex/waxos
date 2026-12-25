#!/bin/sh
# pix shows a PNG of 2 by 2 pixels & some JPEGs, & what isn't a picture gives an error
#   sh candles/pix/test/run.sh     after ./run.sh -n -l pix, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export CPU=${CPU:-linux}
bad() { echo "pix: $*"; exit 1; }
# red & green, then blue & white
echo 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVQI12P4z8DA8J+BkYHh////DAAe9gT9SMYJHwAAAABJRU5ErkJggg==' | base64 -d >"$tmp/a.png"
echo nothing >"$tmp/b.png"
./run.sh -q -l pix -g "$tmp/a.ppm" -r "$tmp" -- timeout 2 pix b.png a.png </dev/null >"$tmp/out" 2>&1 || :
grep -q 'b.png: Not a PNG' "$tmp/out" || { cat "$tmp/out"; bad "it took a file that isn't a PNG"; }
# it's in the middle, as large as it is, with 0x20 all around
size=$(sed -n 2p "$tmp/a.ppm")
got=$(tail -c +$(($(head -n 3 "$tmp/a.ppm" | wc -c) + 1)) "$tmp/a.ppm" | od -An -v -t x1 -w3 | awk -v w="${size% *}" -v h="${size#* }" '
	$0 != " 20 20 20" { printf "%s%d,%d%s", s, (NR - 1) % w - w / 2, int((NR - 1) / w) - h / 2, $0; s = "; " }')
[ "$got" = "-1,-1 ff 00 00; 0,-1 00 ff 00; -1,0 00 00 ff; 0,0 ff ff ff" ] || bad "it shows $got"
# JPEGs of 16 by 16 pixels: red, a progressive one that's blue, & red as CMYK. The last has only a JPEG's first bytes
echo '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAQABADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAABwn/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCdAAYqm//Z' | base64 -d >"$tmp/red.jpg"
echo '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wgARCAAQABADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAVAQEBAAAAAAAAAAAAAAAAAAAFCP/aAAwDAQACEAMQAAABnsVSH//EABQQAQAAAAAAAAAAAAAAAAAAACD/2gAIAQEAAQUCH//EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQMBAT8Bf//EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQIBAT8Bf//EABQQAQAAAAAAAAAAAAAAAAAAACD/2gAIAQEABj8CH//EABQQAQAAAAAAAAAAAAAAAAAAACD/2gAIAQEAAT8hH//aAAwDAQACAAMAAAAQC//EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQMBAT8Qf//EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQIBAT8Qf//EABQQAQAAAAAAAAAAAAAAAAAAACD/2gAIAQEAAT8QH//Z' | base64 -d >"$tmp/blue.jpg"
echo '/9j/7gAOQWRvYmUAZAAAAAAC/9sAQwAQCwwODAoQDg0OEhEQExgoGhgWFhgxIyUdKDozPTw5Mzg3QEhcTkBEV0U3OFBtUVdfYmdoZz5NcXlwZHhcZWdj/9sAQwEREhIYFRgvGhovY0I4QmNjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2Nj/8AAFAgAEAAQBAERAAIRAQMRAQQRAP/EABYAAQEBAAAAAAAAAAAAAAAAAAAFB//EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAWAQEBAQAAAAAAAAAAAAAAAAAABQb/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADgQBAAIRAxEEAAA/ALSowbQAAAAH/9k=' | base64 -d >"$tmp/cmyk.jpg"
printf '\377\330\377' >"$tmp/bad.jpg"
pids=
for f in red blue cmyk; do
	./run.sh -q -l pix -g "$tmp/$f.ppm" -r "$tmp" -- timeout 2 pix bad.jpg $f.jpg </dev/null >"$tmp/$f" 2>&1 &
	pids="$pids $!"
done
for p in $pids; do wait $p || :; done
for f in red blue cmyk; do
	grep -q '^pix: bad.jpg: ' "$tmp/$f" || { cat "$tmp/$f"; bad "it took a JPEG with nothing in it"; }
	got=$(tail -c +$(($(head -n 3 "$tmp/$f.ppm" | wc -c) + 1)) "$tmp/$f.ppm" | od -An -v -t x1 -w3 | grep -v ' 20 20 20' | sort | uniq -c | awk '{ $1 = $1; print }')
	case $f in red) want='256 fe 00 00' ;; blue) want='256 00 00 fe' ;; cmyk) want='256 fd 00 00' ;; esac
	[ "$got" = "$want" ] || bad "$f.jpg shows $got"
done
if ./run.sh -q -l pix -r "$tmp" -- pix b.png </dev/null >"$tmp/out" 2>&1; then bad "it has nothing to show, but ended with 0"; fi
echo ok
