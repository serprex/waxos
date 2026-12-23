printf 'hello world\n' >in
x uuencode in dec | ok 0 '' uudecode
ok 0 'hello world\n' cat dec
x uuencode -m in dec2 | ok 0 '' uudecode
ok 0 'hello world\n' cat dec2
x uuencode -m in x | ok 0 'hello world\n' uudecode -o /dev/stdout
printf 'begin 644 f\n#0V%%T\n`\nend\n' | ok 0 'Cat' uudecode -o /dev/stdout
printf 'nothing\n' | bad 1 '' uudecode
# the mode is the begin line's, whatever the umask
printf 'begin 751 um\n#0V%%T\n`\nend\n' | ok 0 '-rwxr-x--x\n' sh -c 'umask 77; uudecode; ls -l um | cut -c 1-10'
printf 'begin u=rw,go=r um\n#0V%%T\n`\nend\n' | ok 0 '-rw-r--r--\n' sh -c 'uudecode; ls -l um | cut -c 1-10'
printf 'begin 9 um\n#0V%%T\n`\nend\n' | bad 1 '' uudecode
