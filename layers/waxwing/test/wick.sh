# in a waxos of its own, w, with a layer that has sh & cat. mk makes candles as wick build does
here=$PWD
mkdir -p w/bin w/etc/waxos/layers
cp /bin/sh /bin/cat /bin/echo w/bin/
printf 'needs \nbin/cat\nbin/echo\nbin/sh\n' >w/etc/waxos/layers/tiny
# mk NAME VERSION NEEDS, of the files in dir p
z=0000000000000000000000000000000000000000000000000000000000000000
mk() {
	{
		echo "name $1"; echo "version $2"; echo "key 0123"; echo "needs $3"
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
ok 0 'a 1\n' wick -r w add a.tar
ok 0 'a 1\n' wick -r w ls
ok 0 '' cmp w/bin/a p/bin/a
ok 0 'one\n' box w a
ok 0 'info\n' ls w/candles/a
ok 0 '' wick -r w check
# the default chandlery, then none, two, & lines that can't be
ok 0 'main https://serprex.github.io/chandlery/index e764fb8fd559f510aa112848d9b54224e764e81b4c45d46222c3a9824215cc26\n' wick chandlery
bad 2 '' wick chandlery x y
ok 0 '' wick -r w chandlery
mkdir w/etc/wick
printf "main https://a/index $z\nmy https://b/index $z\n" >w/etc/wick/chandleries
ok 0 "main https://a/index $z\nmy https://b/index $z\n" wick -r w chandlery
for l in main "main http://a/index $z" "main https://a/index" "main https://a/index x" "main https://a/index ${z}0" "main https://a/index $z x" "Main https://a/index $z"; do
	echo "$l" >w/etc/wick/chandleries
	bad 1 '' wick -r w chandlery
done
printf "main https://a/index $z\nmain https://b/index $z\n" >w/etc/wick/chandleries
bad 1 "main https://a/index $z\n" wick -r w chandlery
rm -r w/etc/wick
# candles from a chandlery. fetch & btget only read a file here: what they're asked for, by the end of the URL or magnet. btget also wants $PE after that.
# fetch puts $sig & $number before an index, & slhdsa is happy with one signature
mkdir -p w/etc/wick net
printf '#!/bin/sh\n[ -f "net/${1##*/}" ] && echo "SLH-DSA-SHA2-128s $sig" && echo "$number" && cat "net/${1##*/}"\n' >net/fetch
printf '#!/bin/sh\n[ "$1 $(cat "$2")" = "%s good" ] && ! grep -q ^SLH "$3"\n' $z >net/slhdsa
export sig=good number=5
printf '#!/bin/sh\nm=${1%%%%&x.pe=*}\n[ "$1 $2 $3" = "$m$PE 9 %s" ] && cat "net/${m##*=}"\n' $z >net/btget
chmod 755 net/fetch net/btget net/slhdsa
wick_() { PATH=$PWD/net:$PATH wick -r w "$@"; }
# entry NAME [KEY]: its line in an index
entry() { echo "$1 1 ${2:-$key} 9 $z magnet:?xt=urn:btmh:1220$z&dn=$1.tar"; }
key=1123$(echo $z | cut -c 5-)
printf "main https://a/one $z\nmy https://b/two $z\n" >w/etc/wick/chandleries
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\necho l\n' >p/bin/l
mk l 1 tiny
sed "s/^key .*/key $key/" p/.info >info; cp info p/.info
(cd p && pax -w -x ustar .info bin/l) >net/l.tar
printf '#!/bin/sh\nl\n' >p/bin/m
rm p/bin/l
mk m 1 'tiny l'
sed "s/^key .*/key $key/" p/.info >info; cp info p/.info
(cd p && pax -w -x ustar .info bin/m) >net/m.tar
{ entry l; entry m; } >net/one
{ entry l $z; entry o; } >net/two
bad 1 '' wick_ add m
bad 1 '' wick_ chandlery main
ok 0 'main has 2 candles\nmy has 2 candles\n' wick_ refresh
bad 2 '' wick_ refresh x
ok 0 'l 1 9\nm 1 9\n' wick_ chandlery main
bad 1 '' wick_ chandlery nosuch
# what it needs comes too, from the first that has it
bad 0 'm 1\nl 1\n' wick_ add m
ok 0 'l\n' box w m
bad 0 'm 1\n' wick_ add m m
# with a peer to ask
export PEER=10.0.2.2:60169 PE='&x.pe=10.0.2.2:60169'
bad 0 'm 1\n' wick_ add m
for PEER in host :1 host: 'a:1&x' a:1:2; do bad 1 '' wick_ add m; done
unset PEER PE
bad 1 '' wick_ add nosuch
bad 1 '' wick_ add ./m
bad 1 '' wick_ add o
# an index that's wrong leaves the old one, & the others are still got
for l in 'l 1' "$(entry ../l)" "$(entry l 12)" "$(entry l; entry l)" "$(entry l) x" '<html>' ''; do
	echo "$l" >net/one
	bad 1 'my has 2 candles\n' wick_ refresh
done
rm net/one
bad 1 'my has 2 candles\n' wick_ refresh
ok 0 'l 1 9\nm 1 9\n' wick_ chandlery main
# one that isn't signed, or has no number, or is older
entry m >net/one
for sig in '' bad; do bad 1 '' wick_ refresh; done
sig=good
for number in '' 0 x '5 5' "$(entry o)" 4; do bad 1 '' wick_ refresh; done
number=6
ok 0 'l 1 9\nm 1 9\n' wick_ chandlery main
# another candle than the index says
entry m $z >net/one
ok 0 'main has 1 candles\nmy has 2 candles\n' wick_ refresh
bad 1 '' wick_ add m
ok 0 '' wick_ rm m l
unset sig number
rm -r w/etc/wick w/var net
# packed with gzip it's the same candle. One that's cut short isn't
deflate a.tar >a.tar.gz
dd if=a.tar.gz of=cut.tar.gz bs=1 count=100 2>/dev/null
bad 1 '' wick -r w add cut.tar.gz
# nor is one that has the whole tar, but not gzip's CRC after it
dd if=a.tar.gz of=cut.tar.gz bs=1 count=$(($(wc -c <a.tar.gz) - 8)) 2>/dev/null
bad 1 '' wick -r w add cut.tar.gz
ok 0 'a 1\n' wick -r w add a.tar.gz
ok 0 'one\n' box w a
# one that needs it
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\necho b; exec a\n' >p/bin/b
mk b 1 'tiny a'
ok 0 'b 1\n' wick -r w add b.tar
ok 0 'b\none\n' box w b
bad 1 '' wick -r w rm a
# a new version, which has one file less
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\necho two\n' >p/bin/a
mk a 2 tiny
ok 0 'a 2\n' wick -r w add a.tar
ok 0 'b\ntwo\n' box w b
ok 1 '' test -e w/lib
# changed files
echo x >>w/bin/a
ok 1 "a: $here/w/bin/a has changed\n" wick -r w check
ok 0 'a 2\n' wick -r w add a.tar
ok 0 '' cmp w/bin/a p/bin/a
rm w/bin/a
ok 1 "a: $here/w/bin/a is gone\n" wick -r w check a
bad 1 '' wick -r w rm a
echo mine >w/bin/a
# a changed one stays, & is then in the way
bad 0 '' wick -r w rm a b a
ok 0 'mine\n' cat w/bin/a
bad 1 '' wick -r w add a.tar
rm w/bin/a
ok 0 '' ls w/candles
ok 0 '' wick -r w ls
ok 0 'cat\necho\nsh\n' ls w/bin
# dirs that were there stay, & those it made go
mkdir w/usr
echo mine >w/usr/mine
rm -r p; mkdir -p p/usr/lib/x p/lib/x
echo one >p/usr/lib/x/one
echo two >p/lib/x/two
mk x 1 tiny
ok 0 'x 1\n' wick -r w add x.tar
ok 0 'one\n' cat w/usr/lib/x/one
# its links to where it was unpacked are gone
ok 0 '' find w/usr/lib/x/one -links +1
ok 0 'x\n' ls w/candles
# no candle has a file that waxwing, who uses it, or another candle has, nor one where they have a dir, or the other way round
clash() { bad 1 '' wick -r w add "$@"; ok 1 '' test -e w/candles/y; ok 1 '' test -e w/ok; }
for f in usr/mine usr/lib/x/one usr/lib/x usr/mine/f bin/cat/f; do
	rm -r p; mkdir -p "p/$(dirname $f)"
	echo y >p/$f
	echo ok >p/ok
	mk y 1 tiny
	clash y.tar
done
ok 0 'mine\n' cat w/usr/mine
ok 0 '' wick -r w check
# nor two that are added at once
rm -r p; mkdir -p p/d
echo y >p/d/f
echo ok >p/ok
mk y 1 tiny
for f in d d/f; do
	rm -r p; mkdir -p "p/$(dirname $f)"
	echo z >p/$f
	mk z 1 tiny
	clash y.tar z.tar
done
# but a file can go from one to another
rm -r p; mkdir -p p/lib/x
echo two >p/lib/x/two
mk y 1 tiny
clash y.tar
rm -r p; mkdir p
echo 3 >p/three
mk x 2 tiny
ok 0 'x 2\ny 1\n' wick -r w add x.tar y.tar
ok 0 'two\n' cat w/lib/x/two
ok 1 '' test -e w/usr/lib
ok 0 '' wick -r w check
ok 0 '' wick -r w rm x y
ok 1 '' test -e w/lib
ok 0 'mine\n' ls w/usr
rm -r w/usr
# what else is in /candles/NAME stays
rm -r p; mkdir p
echo k >p/k
mk k 1 tiny
ok 0 'k 1\n' wick -r w add k.tar
echo saved >w/candles/k/saved
bad 0 '' wick -r w rm k
ok 0 'saved\n' ls w/candles/k
rm -r w/candles/k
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
rm -r p; mkdir -p p/candles/x
echo x >p/candles/x/info
mk c 1 tiny
bad 1 '' wick -r w add c.tar
rm -r p; mkdir p
echo x >p/f
mk c 1 tiny
sed 's/^needs .*/&\nwants cwd/' p/.info >info; cp info p/.info
(cd p && printf '.info\nf\n' | pax -w -x ustar) >c.tar
bad 1 '' wick -r w add c.tar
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
ok 0 'word\nmore\n' box w c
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
# tests: they start in test/, with c's files as tools, & can see its recipe's dir. They run each time, & only leave a file if they put something in $root
echo word >"w/var/wick/$sum"
mv c w/src/candles/
rm w/src/candles/c/test/run.sh
echo ran >w/src/candles/c/test/ran
echo 'build() { case $version in 2) cat ../more /lib/c.txt ran ;; esac; }' >w/src/candles/c/test/candle.sh
for n in 1 2; do
	ok 0 '' sh -c 'wick -r w test c 2>said'
	ok 0 'ran\n' grep -x ran said
done
# what a tool needs is there too. f isn't built with d
mkdir -p w/src/candles/f/test
echo "version=1 needs='tiny d' tools=tiny; build() { :; }" >w/src/candles/f/candle.sh
echo 'build() { cat /lib/d.txt; }' >w/src/candles/f/test/candle.sh
ok 0 '' sh -c 'wick -r w test f 2>said'
ok 0 'word\n' grep -x word said
# one that has no candle to test
mkdir -p w/src/candles/h/test
echo 'version=5 tools=tiny; build() { case $version in 5) cat ran ;; esac; }' >w/src/candles/h/test/candle.sh
echo ran >w/src/candles/h/test/ran
ok 0 '' sh -c 'wick -r w test h 2>said'
ok 0 'ran\n' grep -x ran said
bad 1 '' wick -r w build h
echo 'build() { mkdir "$root/lib"; cat ran >"$root/lib/coverage"; }' >w/src/candles/c/test/candle.sh
bad 0 '' sh -c 'wick -r w test c >tar5'
ok 0 'ran\n' sh -c 'inflate "$(cat tar5)" | pax -r; cat lib/coverage'
echo 'build() { cat nosuch; cat ran; }' >w/src/candles/c/test/candle.sh
bad 1 '' wick -r w test c
echo 'wants=cwd; build() { :; }' >w/src/candles/c/test/candle.sh
bad 1 '' wick -r w test c
# d has none
bad 1 '' wick -r w test d
bad 2 '' wick -r w test
# g has d's version & source. Its own win, & it's built again if d's version changes
mkdir w/src/candles/g
echo word >"w/var/wick/$sum"
cat >w/src/candles/g/candle.sh <<'E'
from=d needs=tiny tools=tiny
build() { mkdir "$root/lib"; cp word "$root/lib/g$version"; }
E
bad 0 '' sh -c 'wick -r w build g >tar6'
ok 0 'g 1\n' sh -c 'wick -r w add "$(cat tar6)"'
ok 0 'word\n' cat w/lib/g1
sed 's/^version=1/version=3/' w/src/candles/d/candle.sh >d3
cp d3 w/src/candles/d/candle.sh
bad 0 '' sh -c 'wick -r w build g >tar7'
ok 0 'g 3\n' sh -c 'wick -r w add "$(cat tar7)"'
ok 0 'word\n' cat w/lib/g3
key() { inflate "$(cat "$1")" | pax -r .info; sed -n 's/^key //p' .info; }
[ "$(key tar6)" != "$(key tar7)" ]
ok 0 '0\n' echo $?
mkdir w/src/candles/g/test
echo 'build() { case $version in 3) cat ../word ;; esac; }' >w/src/candles/g/test/candle.sh
ok 0 '' sh -c 'wick -r w test g 2>said'
ok 0 'word\n' grep -x word said
echo 'version=4' >>w/src/candles/g/candle.sh
bad 0 '' sh -c 'wick -r w build g >tar8'
ok 0 'g 4\n' sh -c 'wick -r w add "$(cat tar8)"'
echo 'from=nosuch version=1' >w/src/candles/g/candle.sh
bad 1 '' wick -r w build g
# what g is from has to set them itself
echo 'from=g' >w/src/candles/g/candle.sh
bad 1 '' wick -r w build g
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
ok 0 'from a source\n' cat w/s
