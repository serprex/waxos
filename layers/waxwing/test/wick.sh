# in a waxos of its own, w, with a layer that has sh & cat. mk makes candles as wick build does
mkdir -p w/bin w/etc/waxos/layers
cp /bin/sh /bin/cat /bin/echo w/bin/
printf 'needs \nbin/cat\nbin/echo\nbin/sh\n' >w/etc/waxos/layers/tiny
# mk NAME VERSION NEEDS [RUN], of the files in dir p
mk() {
	{
		echo "name $1"; echo "version $2"; echo "key 0123"; echo "needs $3"; echo "wants cwd"
		[ -z "$4" ] || echo "run $4"
		(cd p && find . -type f ! -name .info -exec sha256 {} +) | sed 's,  \./, ,' | while read -r s f; do
			case $f in bin/*) echo "file $s 755 $f" ;; *) echo "file $s 644 $f" ;; esac
		done
	} >info
	cp info p/.info
	(cd p && { echo .info; sed -n 's/^file [^ ]* [^ ]* //p' .info; } | pax -w -x ustar) >"$1.tar"
}
mkdir -p p/bin p/lib
printf '#!/bin/sh\ncat /lib/a.txt\n' >p/bin/a
echo one >p/lib/a.txt
mk a 1 tiny
ok 0 'a 1, wants cwd\n' wick -r w add a.tar
ok 0 'a 1 cwd\n' wick -r w ls
ok 0 '#!/bin/sh\n# made by wick for a\nexec box -d . /candles/a/root a "$@"\n' cat w/bin/a
ok 0 'one\n' box w/candles/a/root a
ok 0 '' wick -r w check
# packed with gzip it's the same candle. One that's cut short isn't
deflate a.tar >a.tar.gz
dd if=a.tar.gz of=cut.tar.gz bs=1 count=100 2>/dev/null
bad 1 '' wick -r w add cut.tar.gz
ok 0 'a 1, wants cwd\n' wick -r w add a.tar.gz
ok 0 'one\n' box w/candles/a/root a
# a has no run. That of r has an arg, & more can follow
bad 1 '' wick -r w run a
bad 1 '' wick -r w run nosuch
bad 2 '' wick -r w run
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\necho "$#" "$@"; pwd\n' >p/bin/r
mk r 1 tiny 'r x'
ok 0 'r 1, wants cwd\n' wick -r w add r.tar
ok 0 "3 x y z  w\n$(pwd -P)\n" wick -r w run r y 'z  w'
ok 0 '3 x y z\n/tmp\n' sh -c 'w=$PWD/w; cd / && wick -r "$w" run r y z'
ok 0 '' wick -r w rm r
mk r 1 tiny 'r $(x)'
bad 1 '' wick -r w add r.tar
# one that needs it has its files
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\necho b; exec a\n' >p/bin/b
mk b 1 'tiny a'
ok 0 'b 1, wants cwd\n' wick -r w add b.tar
ok 0 'b\none\n' box w/candles/b/root b
bad 1 '' wick -r w rm a
# & the new ones, when that's added again
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\necho two\n' >p/bin/a
mk a 2 tiny
ok 0 'a 2, wants cwd\n' wick -r w add a.tar
ok 0 'b\ntwo\n' box w/candles/b/root b
ok 1 '' test -e w/candles/a/root/lib/a.txt
# changed files
echo x >>w/candles/a/root/bin/a
ok 1 'a: bin/a has changed\n' wick -r w check
bad 1 '' wick -r w add b.tar
ok 0 'a 2, wants cwd\n' wick -r w add a.tar
rm w/candles/a/root/bin/a
ok 1 'a: bin/a is gone\n' wick -r w check a
ok 0 '' wick -r w rm a b
ok 0 '' wick -r w ls
ok 0 'cat\necho\nsh\n' ls w/bin
# what it won't take: a need or a program that's there, files not in .info, & ways out
mk c 1 nosuch
bad 1 '' wick -r w add c.tar
rm -r p; mkdir -p p/bin
echo x >p/bin/cat
mk c 1 tiny
bad 1 '' wick -r w add c.tar
echo y >p/bin/cat
(cd p && printf '.info\nbin/cat\n' | pax -w -x ustar) >c.tar
bad 1 '' wick -r w add c.tar
rm -r p; mkdir p
echo x >p/f
mk c 1 tiny
echo x >p/more
(cd p && printf '.info\nf\nmore\n' | pax -w -x ustar) >c.tar
bad 1 '' wick -r w add c.tar
for to in ../../out /out d/../../out; do
	(cd p && printf '.info\nf\n' | pax -w -x ustar -s ",^f\$,$to,") >c.tar
	bad 1 '' wick -r w add c.tar
done
rm p/f
ln -s /etc/passwd p/f
(cd p && printf '.info\nf\n' | pax -w -x ustar) >c.tar
bad 1 '' wick -r w add c.tar
bad 1 '' wick -r w add nosuch.tar
ok 1 '' test -e w/candles/c
bad 2 '' wick
# building: c is built with d, a candle, & with tiny. e needs itself
rm -r w p
mkdir -p w/bin w/etc/waxos/layers w/var/wick w/src/candles/c w/src/candles/d w/src/candles/e
cp /bin/sh /bin/cat /bin/cp /bin/chmod /bin/mkdir w/bin/
printf 'needs \nbin/cat\nbin/chmod\nbin/cp\nbin/mkdir\nbin/sh\n' >w/etc/waxos/layers/tiny
echo word >word
sum=$(sha256 <word)
cat >w/src/candles/d/candle.sh <<E
version=1 source='http://x/word $sum' needs=tiny tools=tiny
build() { mkdir "\$root/lib"; cp word "\$root/lib/d.txt"; }
E
cat >w/src/candles/c/candle.sh <<'E'
version=2 needs=tiny tools='tiny d'
build() { mkdir "$root/lib"; cat /lib/d.txt more >"$root/lib/c.txt"; cp c.sh "$root/bin/c"; }
E
echo more >w/src/candles/c/more
printf '#!/bin/sh\ncat /lib/c.txt\n' >w/src/candles/c/c.sh
echo 'version=1 tools=e' >w/src/candles/e/candle.sh
bad 1 '' wick -r w build c
cp word "w/var/wick/$sum"
bad 0 '' sh -c 'wick -r w build c >tar'
ok 0 'c 2\n' sh -c 'wick -r w add "$(cat tar)"'
ok 0 'word\nmore\n' box w/candles/c/root c
# it's not built again, unless what it's made of changes
ok 0 '' sh -c 'wick -r w build c | cmp - tar'
# nor for a test
mkdir w/src/candles/c/test
echo x >w/src/candles/c/test/run.sh
ok 0 '' sh -c 'wick -r w build c | cmp - tar'
echo changed >>w/src/candles/c/more
bad 0 '' sh -c 'wick -r w build c >tar2'
ok 1 '' cmp -s tar tar2
echo x >>"w/var/wick/$sum"
echo >>w/src/candles/d/candle.sh
bad 1 '' wick -r w build c
bad 1 '' wick -r w build e
bad 1 '' wick -r w build nosuch
# a recipe by its path, with tools from the usual place
mv w/src/candles/c .
echo word >"w/var/wick/$sum"
bad 0 "" sh -c "wick -r w build ./c/ >tar3"
ok 0 "" test -f "$(cat tar3)"
bad 1 "" wick -r w build ./nosuch
bad 2 '' wick -r w build
# a source in a tar from before POSIX, with s-1/f in it
printf '\037\213\010\000\000\000\000\000\002\003\355\321\101\012\302\060\024\105\321\214\135\105\066\120\064\265\211\353\021\151\147\122\150\350\376\015\016\213\016\043\010\347\114\336\037\377\133\207\164\016\235\135\232\133\316\357\155\216\373\341\316\151\054\041\346\100\157\265\365\137\176\320\277\114\323\367\376\251\034\373\217\351\032\242\072\375\055\333\372\214\367\130\327\175\173\314\047\377\000\000\000\000\000\000\000\000\200\177\362\002\104\001\222\203\000\050\000\000' >s.tar.gz
sum=$(sha256 <s.tar.gz)
cp s.tar.gz "w/var/wick/$sum"
cat >w/src/candles/d/candle.sh <<E
version=1 source='http://x/s.tar.gz $sum' needs=tiny tools=tiny
build() { cat s-1/f >"\$root/s"; }
E
bad 0 '' sh -c 'wick -r w build d >tar4'
ok 0 'd 1\n' sh -c 'wick -r w add "$(cat tar4)"'
ok 0 'from a source\n' cat w/candles/d/root/s
