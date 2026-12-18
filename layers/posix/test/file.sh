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
# -m & -M: test files
printf 'AB\001\002\377\377xyz w\n' >file.x
printf '0\ts\tAB\tab file\n>2\tuC\t1\t, one %%d\n>2\tshort\t0x201\t, short %%x\n>4\tbyte\t-1\t, byte %%d\n>6\ts\txyz\\ w\t, has %%s.\n>3\tuC\t9\t, no\n0\ts\tA\tnot this\n' >magic
ok 0 'file.x: ab file, one 1, short 201, byte -1, has xyz w.\n' file -m magic file.x
ok 0 'file.t: ascii text\n' file -m magic file.t
ok 0 'file.s: commands text\n' file -m magic file.s
ok 0 'file.s: data\n' file -M magic file.s
ok 0 'file.s: commands text\n' file -M magic -d file.s
printf '0\ts\t#!\tmine\n' >magic2
ok 0 'file.s: mine\n' file -m magic2 file.s
ok 0 'file.s: mine\n' file -m magic2 -d file.s
ok 0 'file.s: commands text\n' file -d -m magic2 file.s
ok 0 'file.d: directory\n' file -M magic2 file.d
# comparisons, masks & octal
m() { printf "$1" >magic3; ok 0 "file.x: $2\n" file -M magic3 file.x; }
m '2 uS >512 more\n' more
m '2 uS <513 less\n' data
m '4 u1 >0 %%u\n' 255
m '4 d1 <0 %%d\n' -1
m '4 u1&0x0f 15 masked %%u\n' 'masked 15'
m '2 u1 &1 set\n' set
m '2 u1 ^1 clear\n' data
m '03 u1 x any %%03o\n' 'any 002'
m '0 s \\101B octal\n' octal
m '11 uL x too far\n' data
m '# a comment\n\n0 string AB [%%-4s]\n' '[AB  ]'
printf 'junk\n' >magic4
bad 1 '' file -m magic4 file.x
bad 1 '' file -m nosuch file.x
