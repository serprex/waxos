printf 'hello world\n' >in
x uuencode in dec | ok 0 '' uudecode
ok 0 'hello world\n' cat dec
x uuencode -m in dec2 | ok 0 '' uudecode
ok 0 'hello world\n' cat dec2
x uuencode -m in x | ok 0 'hello world\n' uudecode -o /dev/stdout
printf 'begin 644 f\n#0V%%T\n`\nend\n' | ok 0 'Cat' uudecode -o /dev/stdout
printf 'nothing\n' | bad 1 '' uudecode
