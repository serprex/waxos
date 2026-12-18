mkdir file.d
printf 'hi\n' >file.t
: >file.e
printf '#!/bin/sh\n' >file.s
printf '\0\1\2' >file.b
printf 'h\303\251\n' >file.u
ln -s file.t file.l
ok 0 'file.d: directory\n' file file.d
ok 0 'file.t: ascii text\n' file file.t
ok 0 'file.u: UTF-8 text\n' file file.u
ok 0 'file.e: empty\n' file file.e
ok 0 'file.s: commands text\n' file file.s
ok 0 'file.b: data\n' file file.b
ok 0 'file.l: ascii text\n' file file.l
ok 0 'file.l: symbolic link to file.t\n' file -h file.l
ok 0 'file.t: regular file\n' file -i file.t
ok 0 'nosuch: cannot open\n' file nosuch
bad 2 '' file -m magic file.t
