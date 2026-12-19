printf 'hello world' | bad 0 'hello world' dd
printf 'hello world' | bad 0 'HELLO WORLD' dd conv=ucase
printf 'hello world' | bad 0 'lo w' dd bs=1 skip=3 count=4
printf 'abcd' | bad 0 'badc' dd conv=swab
printf 'ab\ncdefg\n' | bad 0 'ab  cdef' dd cbs=4 conv=block
printf 'ab  cdef' | bad 0 'ab\ncdef\n' dd cbs=4 conv=unblock
printf 'abc' | bad 0 'abc\0\0' dd bs=5 conv=sync
printf 'hello' | bad 0 '' dd of=o bs=2
ok 0 'hello' cat o
bad 2 '' dd foo=1
bad 2 '' dd conv=ebcdic,ascii
# EBCDIC: A B C newline a 1 ^ are C1 C2 C3 25 81 F1 9A, & ibm has ^ as 5F
printf 'ABC\na1^' | bad 0 '\301\302\303\045\201\361\232' dd conv=ebcdic
printf '^' | bad 0 '\137' dd conv=ibm
printf '\301\302\303\045\201\361' | bad 0 'ABC\na1' dd conv=ascii
printf 'a\nbc\n' | bad 0 '\201\100\202\203' dd conv=ebcdic cbs=2
printf '\201\100\202\203' | bad 0 'a\nbc\n' dd conv=ascii cbs=2
printf '\201' | bad 0 'A' dd conv=ascii,ucase
# seek= keeps what's before it, & cuts the rest unless notrunc
printf 0123456789 >o
printf ab | bad 0 '' dd of=o bs=2 seek=2
ok 0 '0123ab' cat o
printf 0123456789 >o
printf ab | bad 0 '' dd of=o bs=2 seek=2 conv=notrunc
ok 0 '0123ab6789' cat o
printf x | bad 0 '' dd of=o bs=1 seek=2
ok 0 '01x' cat o
rm -f o2
printf x | bad 0 '' dd of=o2 bs=1 seek=2
ok 0 '\0\0x' cat o2
printf x | bad 0 '' dd of=/dev/null
# /dev/full reads as zeros, & is always out of room
bad 0 '\0\0\0' dd if=/dev/full bs=3 count=1
printf x | bad 1 '' dd of=/dev/full
bad 1 '' sh -c 'echo a | cat >/dev/full'
# a hole takes no room & reads as zeros. Cut then made longer, what was there is gone
ok 0 '3145728000\n' sh -c 'dd if=/dev/null of=ds bs=1048576 seek=3000 2>/dev/null; wc -c <ds | tr -d " "'
# a browser's files have no holes
if [ ! -d /etc/waxos ] || [ -f /waxhost ]; then ok 0 '1\n' sh -c 'echo $(($(du -k ds | cut -f1) < 100)); rm ds'; fi
ok 0 'ab\0\0\0\0x' sh -c 'printf abcdef >ds; printf x | dd of=ds bs=2 seek=1 2>/dev/null; dd if=/dev/null of=ds bs=1 seek=2 2>/dev/null; printf x | dd of=ds bs=1 seek=6 conv=notrunc 2>/dev/null; cat ds'
# only waxos's /tmp is small enough to fill
if [ -f /waxhost ]; then
	ok 0 '1\n0\n' sh -c 'a=$(df -k / | awk "NR == 2 { print \$4 }"); dd if=/dev/zero of=ds bs=1048576 2>/dev/null; echo $?; rm ds; b=$(df -k / | awk "NR == 2 { print \$4 }"); echo $(((a - b) / 65536))'
fi
