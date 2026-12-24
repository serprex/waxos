mkdir ls.d ls.d/c ls.s ls.t
: >ls.d/b
: >ls.d/a
: >ls.d/.h
ln -s a ls.d/l
chmod 644 ls.d/a ls.d/b
chmod 755 ls.d/c
printf x >ls.s/x
printf xyz >ls.s/y
printf xy >ls.s/z
touch -t 200001010000 ls.t/o
touch -t 201001010000 ls.t/n
ok 0 'a\nb\nc\nl\n' ls ls.d
ok 0 '.\n..\n.h\na\nb\nc\nl\n' ls -a ls.d
ok 0 '.h\na\nb\nc\nl\n' ls -A ls.d
ok 0 'a\nb\nc/\nl@\n' ls -F ls.d
ok 0 'a\nb\nc/\nl\n' ls -p ls.d
ok 0 'l\nc\nb\na\n' ls -r ls.d
ok 0 'a, b, c, l\n' ls -m ls.d
ok 0 'ls.d\n' ls -d ls.d
ok 0 'ls.d/a\n' ls ls.d/a
ok 0 'ls.d/a\n\nls.d:\na\nb\nc\nl\n' ls ls.d/a ls.d
ok 0 'ls.d:\na\nb\nc\nl\n\nls.d/c:\n' ls -R ls.d
ok 0 'y\nz\nx\n' ls -S ls.s
ok 0 'n\no\n' ls -t ls.t
ok 0 'o\nn\n' ls -tr ls.t
export COLUMNS=4
ok 0 'a  c\nb  l\n' ls -C ls.d
ok 0 'a  b\nc  l\n' ls -x ls.d
unset COLUMNS
filt='sed 1d | awk "{print \$1, \$NF}"'
ok 0 '-rw-r--r-- a\n-rw-r--r-- b\ndrwxr-xr-x c\nlrwxrwxrwx a\n' ls -l ls.d
filt='awk "{print \$5, \$6, \$7, \$8, \$9}"'
ok 0 '0 Jan 1 2000 ls.t/o\n' ls -l ls.t/o
# a device shows major, minor in place of the size
filt='awk "{print \$1, \$5, \$6, \$NF}"'
ok 0 'crw-rw-rw- 1, 3 /dev/null\n' ls -l /dev/null
ok 0 'crw-rw-rw- 1, 7 /dev/full\n' ls -l /dev/full
filt='awk "{print \$5, \$6, \$NF}"'
ok 0 '5, 1 /dev/console\n' ls -l /dev/console
filt=
bad 1 '' ls nosuch
