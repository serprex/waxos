# what inflate can't unpack isn't right. Nothing, one byte, & a match that overlaps itself
for s in '' a abcabcabcabcabc; do
	printf %s "$s" >d.a
	ok 0 "$s" sh -c 'deflate d.a | inflate'
	ok 0 "$s" sh -c 'deflate <d.a | inflate'
done
# more than one block, & matches from up to 32 KB before
awk 'BEGIN { for (i = 0; i < 40000; i++) { x = (x * 1103 + 12345) % 65521; print x, i % 700 } }' >d.b
ok 0 '' sh -c 'deflate d.b | inflate | cmp - d.b'
# the longest matches
awk 'BEGIN { for (i = 0; i < 100000; i++) printf "x" }' >d.c
ok 0 '' sh -c 'deflate d.c >d.z; inflate d.z | cmp - d.c'
ok 0 '' sh -c '[ $(wc -c <d.z) -lt 300 ]'
# all bytes, with none more common
awk 'BEGIN { for (i = 0; i < 256; i++) printf "%c", i }' >d.d
ok 0 '' sh -c 'deflate d.d | inflate | cmp - d.d'
bad 1 '' deflate nosuch
bad 2 '' deflate d.a d.b
