printf 'Cat' | ok 0 'begin 644 f\n#0V%%T\n`\nend\n' uuencode f
printf 'Cat' | ok 0 'begin-base64 644 f\nQ2F0\n====\n' uuencode -m f
printf 'ab' | ok 0 'begin-base64 644 f\nYWI=\n====\n' uuencode -m f
printf 'hello world\n' >in
ok 0 'begin 644 out\n,:&5L;&\\@=V]R;&0*\n`\nend\n' uuencode in out
bad 2 '' uuencode
chmod 750 in
ok 0 'begin 750 out\n' sh -c 'uuencode in out | head -n 1'
printf 'Cat' | ok 0 'begin 600 f\n' sh -c 'umask 77; uuencode f | head -n 1'
