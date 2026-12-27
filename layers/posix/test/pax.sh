mkdir -p pax.d/s pax.c
printf hello >pax.d/a
printf x >pax.d/s/b
ln -s a pax.d/l
L=dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
mkdir -p pax.long/$L
: >pax.long/$L/f
ok 0 '' pax -w -f pax.tar pax.d
ok 0 'pax.d\npax.d/a\npax.d/l\npax.d/s\npax.d/s/b\n' pax -f pax.tar
ok 0 'pax.d/s\npax.d/s/b\n' pax -f pax.tar pax.d/s
ok 0 'pax.d/a\n' pax -f pax.tar '*a'
ok 0 'pax.d\npax.d/a\npax.d/l\n' pax -c -f pax.tar pax.d/s
ok 0 '' pax -w -x cpio -f pax.cpio pax.d
ok 0 'pax.d\npax.d/a\npax.d/l\npax.d/s\npax.d/s/b\n' pax -f pax.cpio
ok 0 '' pax -rw pax.d pax.c
ok 0 'hello' cat pax.c/pax.d/a
ok 0 'a\n' readlink pax.c/pax.d/l
mv pax.d pax.orig
ok 0 '' pax -r -f pax.tar
ok 0 'hello' cat pax.d/a
ok 0 'a\n' readlink pax.d/l
ok 0 'x' cat pax.d/s/b
printf changed >pax.d/a
ok 0 '' pax -r -k -f pax.tar
ok 0 'changed' cat pax.d/a
ok 0 '' pax -r -f pax.tar pax.d/a
ok 0 'hello' cat pax.d/a
rm -r pax.d
ok 0 '' pax -r -f pax.cpio
ok 0 'hello' cat pax.d/a
ok 0 'a\n' readlink pax.d/l
printf 'pax.d/a\n' | ok 0 '' pax -w -f pax.one
ok 0 'pax.d/a\n' pax -f pax.one
ok 0 '' pax -w -a -f pax.one pax.d/s/b
ok 0 'pax.d/a\npax.d/s/b\n' pax -f pax.one
ok 0 '' pax -w -f pax.l pax.long
ok 0 "pax.long\npax.long/$L\npax.long/$L/f\n" pax -f pax.l
bad 1 '' pax -w -x ustar -f pax.u pax.long
bad 2 '' pax -w -x nosuch pax.d
printf junk | bad 1 '' pax
# -s
ok 0 'P/d\nP/d/a\nP/d/l\nP/d/s\nP/d/s/b\n' pax -s ',pax.,P/,' -f pax.tar
ok 0 'pax.d\npax.d/l\npax.d/s\npax.d/s/b\n' pax -s ',.*/a$,,' -f pax.tar
ok 0 'Pax.d\nPax.d/a\nPax.d/l\nPax.d/s\nPax.d/s/b\n' pax -s ,p,P, -s ,a,A,g -f pax.tar
bad 0 'qax.d\nqax.d/a\nqax.d/l\nqax.d/s\nqax.d/s/b\n' pax -s ,p,q,p -f pax.tar
ok 0 'paxd.\npaxd./a\npaxd./l\npaxd./s\npaxd./s/b\n' pax -s ',\(.\)\(d\),\2\1,' -f pax.tar
bad 2 '' pax -s ,a,b -f pax.tar
bad 2 '' pax -s '' -f pax.tar
ok 0 '' pax -w -s ,pax.d,new, -f pax.s pax.d
ok 0 'new\nnew/a\nnew/l\nnew/s\nnew/s/b\n' pax -f pax.s
ok 0 '' pax -r -s ,new,px1, -s ,zz,yy, -f pax.s
ok 0 'hello' cat px1/a
ok 0 '' pax -r -s ,^a,A,S -s ,new,px2, -f pax.s
ok 0 'A\n' readlink px2/l
# a link to a renamed file links to its new name
mkdir hl; printf 1 >hl/x; ln hl/x hl/y
ok 0 '' pax -w -f pax.hl hl
ok 0 '' pax -r -s ,hl,hm, -f pax.hl
ok 0 '' test hm/x -ef hm/y
# -o
rm -r hm
ok 0 '' pax -w -o linkdata -f pax.ld hl
ok 0 'hl 0\nhl/x 1\nhl/y 1\n' pax -o 'listopt=%F %(size)d' -f pax.ld
ok 0 '' pax -r -s ,hl,hm, -f pax.ld
ok 0 '' test hm/x -ef hm/y
touch -d 2001-02-03T04:05:06.25Z hl/x
ok 0 '' pax -w -o times -f pax.t hl/x
ok 0 'hl/x|981173106|Feb  3 04:05 2001|2001-02-03\n' pax -o 'listopt=%(path)s|%(mtime)s|%T|%(mtime=%F)T' -f pax.t
ok 0 '1\n' sh -c 'grep -c "mtime=981173106.250000000" pax.t'
rm hl/x
ok 0 '' pax -r -f pax.t
ok 0 '' pax -w -o times -f pax.t2 hl/x
ok 0 '1\n' sh -c 'grep -c "mtime=981173106.250000000" pax.t2'
ok 0 '-rw-r--r--|-|0644|[hl/x      ]|[hl/]|root x\n' pax -o 'uname:=root,gname:=x' -o 'listopt=%M|%.1M|%#.4(mode)o|[%-10F]|[%.3s]|%(uname)s %(gname)s' -f pax.t
ok 0 'l -> a\n' pax -o 'listopt=%L' -s ,.*/l,l, -f pax.tar pax.d/l
# keywords: = goes in a global header, := in each file's, & delete takes them out
ok 0 '' pax -w -o comment=hi,uname=glob,gname:=each -f pax.k pax.d/a pax.d/s/b
ok 0 'glob each hi\nglob each hi\n' pax -o 'listopt=%(uname)s %(gname)s %(comment)s' -f pax.k
ok 0 'glob mine\nglob mine\n' pax -o gname:=mine -o 'listopt=%(uname)s %(gname)s' -f pax.k
ok 0 '[]\n[]\n' pax -o 'delete=comm*' -o 'listopt=[%(comment)s]' -f pax.k
ok 0 'a,b\na,b\n' pax -o 'comment:=a\,b' -o 'listopt=%(comment)s' -f pax.k
ok 0 '' pax -w -o 'gname:=g,exthdr.name=%d+%f%%' -f pax.e pax.d/s/b
ok 0 '1\n' sh -c 'grep -c "pax.d/s+b%" pax.e'
bad 2 '' pax -o linkdata=1 -f pax.tar
bad 2 '' pax -o invalid=what -f pax.tar
ok 0 '' pax -rw -o mtime:=1000000000 pax.d/a pax.c
ok 0 'Sep 2001\n' sh -c 'ls -l pax.c/pax.d/a | { read m l u g s a b c d; echo $a $c; }'
# devices
ok 0 '' pax -w -f pax.dev /dev/null
ok 0 'c 1 3 1,3\n' pax -o 'listopt=%.1M %(devmajor)d %(devminor)d %D' -f pax.dev
ok 0 '' pax -w -x cpio -f pax.dev2 /dev/null
ok 0 'c 1,3\n' pax -o 'listopt=%.1M %D' -f pax.dev2
ok 0 '' pax -r -s ,/dev/,hl/, -f pax.dev
ok 0 '' test -c hl/null
# a ustar name takes 155 bytes, / & 100
d=$(printf '%0155d' 1)
f=$(printf '%0100d' 2)
mkdir "$d"
echo long >"$d/$f"
pax -w -x ustar -f long.tar "$d/$f"
ok 0 "$d/$f\n" pax -f long.tar
rm -r "$d"
ok 0 '' pax -r -f long.tar
ok 0 'long\n' cat "$d/$f"
# a dir gets its times & mode after what's in it is made, also when its mode allows nothing in it
mkdir -p late/s lateout latecopy
echo hi >late/s/f
touch -t 200101010000 late/s late
chmod 500 late/s
pax -w -f late.tar late
ok 0 '' sh -c 'cd lateout && pax -r -f ../late.tar'
ok 0 '' pax -rw late latecopy
for x in lateout latecopy; do
	ok 0 'hi\n' cat $x/late/s/f
	filt='cut -c 1-10' ok 0 'drwxr-xr-x\n' ls -ld $x/late
	filt='cut -c 1-10' ok 0 'dr-x------\n' ls -ld $x/late/s
	ok 0 '' sh -c "touch -t 200101010001 ref; [ ! $x/late -nt ref ] && [ ! $x/late/s -nt ref ]"
	chmod 700 $x/late/s
done
chmod 700 late/s
# archives longer than what's read at once, also from a pipe, & with more added
mkdir -p big bigout
awk 'BEGIN { while (n++ < 40000) print n }' >big/a
awk 'BEGIN { while (n++ < 30001) print n * 7 }' >big/b
: >big/c
for x in pax cpio; do
	pax -w -x $x -f big.$x big/a big/b
	ok 0 '' pax -w -a -x $x -f big.$x big/c big/a
	ok 0 'big/a\nbig/b\nbig/c\nbig/a\n' pax -f big.$x
	ok 0 'big/b\n' sh -c "cat big.$x | pax big/b"
	rm -rf bigout/big
	ok 0 '' sh -c "cat big.$x | (cd bigout && pax -r)"
	for f in a b c; do ok 0 '' cmp big/$f bigout/big/$f; done
	# without its end, in a file's data & in a header
	dd if=big.$x of=cut bs=1000 count=100 2>/dev/null
	bad 1 'big/a\n' pax -f cut
	bad 1 '' sh -c 'cd bigout && pax -r -f ../cut'
	dd if=big.$x of=cut bs=50 count=1 2>/dev/null
	bad 1 '' pax -f cut
done
