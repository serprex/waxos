printf a >mv.a
ok 0 '' mv mv.a mv.b
ok 1 '' test -e mv.a
ok 0 'a' cat mv.b
mkdir mv.d mv.e
: >mv.f
ok 0 '' mv mv.b mv.d
ok 0 'a' cat mv.d/mv.b
bad 1 '' mv mv.d/mv.b mv.d/mv.b
bad 1 '' mv nosuch mv.c
bad 1 '' mv mv.e mv.f
ok 0 '' mv mv.e mv.d
ok 0 '' test -d mv.d/mv.e
printf 'n\n' | bad 0 '' mv -i mv.f mv.d/mv.b
ok 0 'a' cat mv.d/mv.b
ok 0 '' mv -f mv.f mv.d/mv.b
ok 0 '' cat mv.d/mv.b
bad 1 '' mv mv.d mv.d/mv.e
bad 2 '' mv mv.d
# between file systems: /dev/shm is another one on Linux. waxos has only one
shm=/dev/shm/posixmv.$$
if [ ! -d /etc/waxos ] && mkdir $shm 2>/dev/null; then
	mkdir -p xd/s; printf deep >xd/s/f; x ln -s f xd/s/l; x mkfifo xd/p
	x chmod 751 xd; x touch -t 200001020304 xd/s/f
	ok 0 '' mv xd $shm/xd
	ok 1 '' test -e xd
	ok 0 'deep' cat $shm/xd/s/f
	ok 0 'f\n' readlink $shm/xd/s/l
	ok 0 '' test -p $shm/xd/p
	filt='cut -c1-10'
	ok 0 'drwxr-x--x\n' ls -ld $shm/xd
	filt='awk "{print \$1, \$6, \$7, \$8}"'
	ok 0 '-rw-r--r-- Jan 2 2000\n' ls -l $shm/xd/s/f
	filt=
	mkdir xe; printf 1 >xe/f
	# a dir that isn't empty isn't replaced
	bad 1 '' mv -f $shm/xd/s xe/f
	mkdir xe/s; printf 1 >xe/s/f
	bad 1 '' mv $shm/xd/s xe
	ok 0 'deep' cat $shm/xd/s/f
	x rm xe/s/f
	ok 0 '' mv $shm/xd/s xe
	ok 0 'deep' cat xe/s/f
	ok 1 '' test -e $shm/xd/s
	printf n >$shm/n
	ok 0 '' mv $shm/n xe/f
	ok 0 'n' cat xe/f
	rm -rf $shm
fi
