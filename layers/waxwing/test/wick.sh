# in a waxos of its own, w, with a layer that has sh & cat. mk makes candles as wick build does
here=$PWD
mkdir -p w/bin w/etc/waxos/layers
cp /bin/sh /bin/cat /bin/echo w/bin/
printf 'needs \nbin/cat\nbin/echo\nbin/sh\n' >w/etc/waxos/layers/tiny
# mk NAME VERSION NEEDS [RUN], of the files in dir p, with $wants & $starts
wants=cwd starts=
z=0000000000000000000000000000000000000000000000000000000000000000
mk() {
	{
		echo "name $1"; echo "version $2"; echo "key 0123"; echo "needs $3"; echo "wants $wants"
		[ -z "$starts" ] || echo "starts $starts"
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
ok 0 '#!/bin/sh\n# made by wick for a\nexec box -r -d. /candles/a/root a "$@"\n' cat w/bin/a
ok 0 'one\n' box w/candles/a/root a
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
starts=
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
bad 0 'm 1, wants cwd\nl 1, wants cwd\n' wick_ add m
ok 0 'l\n' box w/candles/m/root m
bad 0 'm 1, wants cwd\n' wick_ add m m
# with a peer to ask
export PEER=10.0.2.2:60169 PE='&x.pe=10.0.2.2:60169'
bad 0 'm 1, wants cwd\n' wick_ add m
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
# g starts s, which starts u. Each has only its own files, & the current dir
cp /bin/box w/bin/
prog() { rm -r p; mkdir -p p/bin p/lib; echo "$1" >"p/lib/$1.txt"; printf "#!/bin/sh\n$2\n" >"p/bin/$1"; }
prog u 'cat /lib/*.txt "$1"'
mk u 1 tiny
prog s 'cat /lib/*.txt; exec u "$1"'
starts=u
mk s 1 tiny
prog g 'cat /lib/*.txt; s "$1"; echo "$?"'
starts=s
mk g 1 tiny g
bad 1 '' wick -r w add g.tar
bad 1 '' wick -r w add g.tar s.tar
ok 1 '' test -e w/candles/g
ok 0 'g 1, wants cwd\ns 1, wants cwd\nu 1, wants cwd\n' wick -r w add g.tar s.tar u.tar
mkdir work
echo file >work/f
ok 0 'g\ns\nu\nfile\n0\n' sh -c 'cd work && wick -r ../w run g f'
bad 1 '' wick -r w rm u
bad 1 '' wick -r w rm s
ok 0 '#!/bin/sh\n# made by wick for s\nexec box -r -v/candles/u/root:/candles/u/root:ro -d. -v/tmp /candles/s/root s "$@"\n' cat w/candles/g/root/bin/s
# a new u gets to g too
prog u 'echo new'
starts=
mk u 2 tiny
ok 0 'u 2, wants cwd\n' wick -r w add u.tar
ok 0 'g\ns\nnew\n0\n' sh -c 'cd work && wick -r ../w run g f'
# but not one that wants more, or leads back to g
wants='cwd net'
mk u 3 tiny
bad 1 '' wick -r w add u.tar
wants=cwd starts=g
mk u 3 tiny
bad 1 '' wick -r w add u.tar
# nor can g be without sh, which the scripts for s are for
printf 'needs \nbin/cat\n' >w/etc/waxos/layers/bare
prog g 'echo'
starts=s
mk g 2 bare
bad 1 '' wick -r w add g.tar
ok 0 'g 1 cwd\ns 1 cwd\nu 2 cwd\n' wick -r w ls
ok 0 '' wick -r w rm g s u
ok 0 'box\ncat\necho\nsh\n' ls w/bin
starts=
# its root is read only. What it wants to keep stays when it's added again
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\necho x >/x || echo no\ncat ~/n; echo "$1" >/var/n\n' >p/bin/k
wants=keep
mk k 1 tiny k
ok 0 'k 1, wants keep\n' wick -r w add k.tar
bad 0 'no\n' wick -r w run k 1
bad 0 'no\n1\n' wick -r w run k 2
ok 0 'k 1, wants keep\n' wick -r w add k.tar
bad 0 'no\n2\n' wick -r w run k 3
# each want has a flag
wants='cwd net screen sound'
mk k 2 tiny k
ok 0 'k 2, wants cwd net screen sound\n' wick -r w add k.tar
ok 0 'exec box -r -d. -n -s -a /candles/k/root k "$@"\n' sed -n 3p w/bin/k
wants=keep
mk k 1 tiny k
ok 0 'k 1, wants keep\n' wick -r w add k.tar
wants=cwd starts=k
mk g 1 tiny
bad 1 '' wick -r w add g.tar
starts=
# paths, read only but for those with rw:. One that isn't there is left out, & so is a layer's own file at one
rm -r p; mkdir -p p/bin
printf '#!/bin/sh\ncat /etc/conf || echo none\necho x >/etc/conf || echo no\necho "$1" >/srv/f\n' >p/bin/k
mkdir -p w/etc w/srv
echo old >w/etc/conf
printf 'needs tiny\netc/conf\n' >w/etc/waxos/layers/conf
wants='cwd /etc/conf rw:/srv' starts=
mk k 3 conf k
ok 0 'k 3, wants cwd /etc/conf rw:/srv\n' wick -r w add k.tar
ok 0 'k 3 cwd /etc/conf rw:/srv\n' wick -r w ls
ok 1 '' test -e w/candles/k/root/etc/conf
rm w/etc/conf
echo new >w/etc/conf
# from work, as a box can't have w/srv at two places
run() { (cd work && wick -r ../w run "$@"); }
bad 0 'new\nno\n' run k 1
ok 0 '1\n' cat w/srv/f
ok 0 'new\n' cat w/etc/conf
rm w/etc/conf
wick -r w add k.tar >/dev/null
bad 0 'none\nno\n' run k 2
echo new >w/etc/conf
ok 0 '[ ! -e /etc/conf ] || case /etc/conf/ in "$(pwd -P)"/*) ;; *) set -- -v/etc/conf:/etc/conf:ro "$@" ;; esac\n' sed -n 4p w/bin/k
ok 0 'exec box -r -d. "$@"\n' sed -n 6p w/bin/k
# the script does the same, for paths of the waxos it's in
echo here >"$here/conf"
wants="cwd $here/conf $here/none"
printf "#!/bin/sh\ncat '$here/conf'\necho x >'$here/conf' || echo no\n" >p/bin/k
mk k 4 tiny k
ok 0 "k 4, wants $wants\n" wick -r w add k.tar
sed "s,/candles/k/root,$here/w&," w/bin/k >k.sh
bad 0 'here\nno\n' sh -c 'cd work && sh ../k.sh'
# in the current dir it's there already, with that one's rights
ok 0 'here\n' sh k.sh
ok 0 'x\n' cat conf
# those it can't have: not whole, one in another, or where it has files of its own
for wants in / // /etc/ /etc/../x /./x '/a*' rw: rw:x etc/conf ro:/etc '/etc /etc/conf' '/etc rw:/etc' /bin /bin/k rw:/bin/k; do
	mk k 5 tiny k
	bad 1 '' wick -r w add k.tar
done
# one it starts can only want those it has
prog s 'cat /etc/conf /srv/f'
wants='/etc/conf /srv/f'
mk s 1 tiny
prog g 's'
starts=s
cp '/bin/[' w/bin/
for wants in cwd /etc/conf '/etc/conf /srv/ff' '/etc/conf /srv/f/x'; do
	mk g 1 tiny g
	bad 1 '' wick -r w add s.tar g.tar
done
for wants in '/etc/conf /srv/f' '/etc rw:/srv'; do
	mk g 1 tiny g
	ok 0 "s 1, wants /etc/conf /srv/f\ng 1, wants $wants\n" wick -r w add s.tar g.tar
	ok 0 'new\n2\n' run g
done
starts= wants='rw:/etc/conf'
prog s 'echo'
mk s 2 tiny
bad 1 '' wick -r w add s.tar
ok 0 '' wick -r w rm g s
rm 'w/bin/['
rm -r w/srv w/etc/conf w/etc/waxos/layers/conf
wants=keep
rm -r p; mkdir -p p/bin
echo 'echo k' >p/bin/k
mk k 1 tiny k
ok 0 'k 1, wants keep\n' wick -r w add k.tar
wants=cwd
# its files are links to where they're from
ok 0 'w/candles/k/root/bin/cat\n' find w/candles/k/root/bin/cat -links +1
ok 0 '' wick -r w rm k
# unboxed. usr/ is left out below a PATH
rm -r p; mkdir -p p/bin p/usr/lib/x
printf '#!/bin/sh\ncat "${0%%/bin/x}/lib/x/one"\n' >p/bin/x
echo one >p/usr/lib/x/one
echo gone >p/usr/lib/x/two
mk x 1 tiny
bad 1 '' wick -r w unbox x
ok 0 'x 1, wants cwd\n' wick -r w add x.tar
mkdir -p w/home/lib/x
bad 1 '' wick -r w unbox x /
echo mine >w/home/lib/x/one
bad 1 '' wick -r w unbox x w/home
ok 1 '' test -e w/home/bin/x
rm w/home/lib/x/one
bad 0 '' wick -r w unbox x w/home
ok 0 'one\n' w/home/bin/x
bad 1 '' wick -r w unbox x w/home
ok 0 'x 1 cwd\n  unboxed to /home\n' wick -r w ls
ok 0 '' wick -r w unbox x
ok 0 '' cmp w/bin/x p/bin/x
ok 0 'one\n' cat w/usr/lib/x/one
# a new one is there too, & what it no longer has isn't
rm p/usr/lib/x/two
echo two >p/usr/lib/x/one
mk x 2 tiny
ok 0 'x 2, wants cwd\n' wick -r w add x.tar
ok 0 'two\n' w/home/bin/x
ok 0 'one\n' ls w/usr/lib/x
ok 0 '' wick -r w check
# changing one, in place of a link, only changes that
rm w/home/lib/x/one
echo changed >w/home/lib/x/one
ok 1 'x: /home/lib/x/one has changed\n' wick -r w check
bad 0 '' wick -r w box x w/home
ok 0 'changed\n' cat w/home/lib/x/one
ok 1 '' test -e w/home/bin
ok 0 '' wick -r w box x
ok 1 '' test -e w/usr
ok 0 '# made by wick for x\n' sed -n 2p w/bin/x
bad 1 '' wick -r w box x
# one that needs it has to be with it
rm -r p; mkdir -p p/bin
echo 'echo y' >p/bin/y
mk y 1 'tiny x'
ok 0 'y 1, wants cwd\n' wick -r w add y.tar
bad 1 '' wick -r w unbox y
ok 0 '' sh -c 'wick -r w unbox x 2>/dev/null; wick -r w unbox y 2>/dev/null'
bad 1 '' wick -r w box x
ok 0 '' wick -r w rm y x
ok 0 'box\ncat\necho\nsh\n' ls w/bin
ok 1 '' test -e w/usr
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
