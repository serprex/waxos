#!/bin/sh
# Builds layers: each one's root dir, with all the files it has in waxos, in out/waxos/LAYER/root. LAYER can be a candle too: a package, see
# candles/docs/candle.md. Its root is waxwing with it installed, & if its recipe has a run, that's what waxos runs when it's given no command
#   ./build.sh [LAYER ..]    waxwing if none is given. sqlite+fetch is waxwing with both candles, which starts as sqlite does
#   CANDLES=DIR ./build.sh ..    has the recipes in DIR too, a whole path, as candles/ of github.com/serprex/chandlery. run.sh & seed.sh take it too
#   ./build.sh -s CANDLE ..  only gets the sources of candles & their tests
# On Linux that's done in waxos itself, by boot/k1.sh, with nothing built before. There wa, the assembler, & wawk, which is the awk used here, are
# built from nothing by boot/.
#   BUILD=node ./build.sh ..    with waxos in node, its kernel as wasm
# run.sh boots a root in QEMU, & js/build.sh a web page.
#
# A layer is a dir in layers/ with a layer.sh, which sets any of:
#   needs='a b'    layers that go in the root first; a later layer can replace their files
#   tools='a b'    layers it's built with. They're built first, in roots of their own, & don't go in this one
#   wa='src dest'  .wa files to build, one a line: the source from the top dir, & where it goes in the root
#   init='cmd'     what waxos runs when it's given no command, kept in /etc/waxos/init. Without one it's that of the last layer before it that has one
#   build() { }    makes any other files. Runs last, from the top dir, with these set, all full paths:
#                  $root the root being made, $out the dir it's in, $roots/LAYER/root another layer's, $host waxrun, which runs a tool
# Of each layer, in the root:
#   root/        as is, at /
#   user/*.wa    built with wa to /bin; scripts (#!) go as they are
#   the source   at /src/LAYER, so waxos can rebuild the tools. Not its test/
# LAYER/test is a layer too, in layers/LAYER/test: it needs LAYER, & its init runs LAYER's tests. Its *.sh go in /test, next to posix's run.sh.
#   ./run.sh -l posix/test                        runs the posix layer's tests
#   ./run.sh -l posix/test+posix-xsi/test         runs those of both on posix-xsi. A later layer's test replaces one with the same name
set -e
cd "$(dirname "$0")"
only=
if [ "$1" = -s ]; then only=1; shift; fi
[ $# -gt 0 ] || set -- waxwing
roots=$PWD/out/waxos
# only waxos has this dir. There, the self layer's waxrun runs the tools
if [ -d /etc/waxos ]; then host=/bin/waxrun boot=/tmp/boot; else host=; fi

# recipes of candles: those in candles/, & in $CANDLES if that's set. They're copied to one dir, as waxos sees only this one
recipes=out/recipes
if [ -z "$host" ]; then
	rm -rf "$recipes"
	mkdir -p out
	cp -R candles "$recipes"
	for d in ${CANDLES:+"$CANDLES"/*}; do
		n=${d##*/}
		[ -f "$d/candle.sh" ] || [ -f "$d/test/candle.sh" ] || continue
		[ ! -e "$recipes/$n" ] || { echo "build.sh: $n is in candles/ too" >&2; exit 1; }
		cp -R "$d" "$recipes/$n"
	done
elif [ ! -d "$recipes" ]; then recipes=candles; fi

# reads a layer's layer.sh, or a candle's candle.sh. Use it in a subshell, so one's settings don't reach another
is_candle() { [ -f "$recipes/$1/candle.sh" ]; }
load() {
	needs= tools= wa= init= version= source= run= from=
	build() { :; }
	if is_candle "$1"; then
		. "$recipes/$1/candle.sh"
		[ -z "$from" ] || source=${source:-$(source=; . "$recipes/$from/candle.sh"; echo "$source")}
	else . "layers/$1/layer.sh"; fi
}
# prints one setting of a layer: get LAYER NAME
get() { (load "$1"; eval "printf '%s\n' \"\$$2\""); }

# sets order to the layers that go in a root, each after those it needs
add() {
	case $1 in *+*) add "${1%%+*}"; add "${1#*+}"; return ;; esac
	case " $order " in *" $1 "*) return ;; esac
	[ -f "layers/$1/layer.sh" ] || is_candle "$1" || { echo "build.sh: no layer or candle $1" >&2; exit 1; }
	if is_candle "$1"; then add waxwing; fi
	for n in $(get "$1" needs); do add "$n"; done
	order="$order $1"
}
# sets todo to the roots to build, each after those it's built with. $2 has the layers that led here
todo=
plan() {
	case " $2 " in *" $1 "*) echo "build.sh: $1 is needed to build itself:$2" >&2; exit 1 ;; esac
	case " $todo " in *" $1 "*) return ;; esac
	order=
	add "$1"
	for l in $order; do
		# wick builds those of candles
		if is_candle "$l"; then continue; fi
		for n in $(get "$l" tools); do plan "$n" "$2 $1"; done
	done
	todo="$todo $1"
}
[ "$only" ] || for layer in "$@"; do plan "$layer" ""; done

# waxos can't reach the network from everywhere, so what candles are built from is got here first. wick checks it
got=
fetch() {
	case " $got " in *" $1 "*) return ;; esac
	got="$got $1"
	is_candle "$1" || return 0
	get "$1" source | while read -r url sum; do
		[ -n "$url" ] && [ ! -f "out/src/$sum" ] || continue
		mkdir -p out/src
		echo "build.sh: getting $url" >&2
		curl -fsSL --connect-timeout 20 --speed-limit 1 --speed-time 30 --retry 3 -o "out/src/$sum.new" "$url"
		mv "out/src/$sum.new" "out/src/$sum"
	done
	for x in $(get "$1" needs) $(get "$1" tools); do fetch "$x"; done
}
if [ -z "$host" ]; then
	if [ "$only" ]; then
		for n in "$@"; do
			is_candle "$n" || is_candle "$n/test" || { echo "build.sh: no candle $n" >&2; exit 1; }
			fetch "$n"
			fetch "$n/test"
		done
		exit
	fi
	order=
	for layer in $todo; do add "$layer"; done
	for l in $order; do fetch "$l"; done
	exec ./boot/k1.sh sh build.sh "$@"
fi

sh boot/boot.sh "$host" "$boot"
PATH=$boot/path:$PATH
# find & the like only look there
for t in box deflate inflate sha256 ustar; do
	wa layers/waxwing/user/$t.wa "/bin/$t"
	chmod +x "/bin/$t"
done

# lists the files layer $l added to the root, for wick: what it needs, then a path a line. The source & tests aren't for running
list_of() {
	(cd "$root" && find . -type f ! -path './src/*' ! -path './test/*' ! -path './etc/waxos/*' | sed 's,^\./,,' | LC_ALL=C sort) >"$out/has"
	{
		echo "needs $(get "$l" needs)"
		LC_ALL=C comm -13 "$out/had" "$out/has"
	} >"$root/etc/waxos/layers/$l"
	mv "$out/has" "$out/had"
}

# Builds the .wa files in a list of "src dest" lines, 8 at a time
assemble() { xargs -n 2 -P 8 wa <"$1"; }

# puts file $1 at $2 in the root, saying so when it replaces another layer's
put() {
	[ -e "$root/$2" ] && echo "build.sh: $l replaces /$2" >&2
	mkdir -p "$(dirname "$root/$2")"
	cp "$1" "$root/$2"
}

# the .wa files of every layer that's in a root, built once. They wait here, in a dir for each layer.
# Relative, as xargs splits the paths on spaces
tmp=out/waxos/wa
rm -rf "$tmp"
mkdir -p "$tmp"
order=
for layer in $todo; do add "$layer"; done
for l in $order; do
	if is_candle "$l"; then continue; fi
	for f in layers/$l/user/*.wa; do
		[ -f "$f" ] || continue
		n=${f##*/}
		echo "$f bin/${n%.wa}"
	done >"$tmp/list"
	mkdir -p "$tmp/$l"
	mv "$tmp/list" "$tmp/$l.list"
	get "$l" wa | sed '/^$/d' >>"$tmp/$l.list"
	while read -r f n; do
		mkdir -p "$(dirname "$tmp/$l/$n")"
		echo "$f $tmp/$l/$n"
	done <"$tmp/$l.list"
done >"$tmp/all"
assemble "$tmp/all"

for layer in $todo; do
	out=$roots/$layer
	root=$out/root
	rm -rf "$root"
	mkdir -p "$root/root" "$root/tmp" "$root/bin" "$root/lib" "$root/src" "$root/etc/waxos/layers"
	: >"$out/had"
	order=
	add "$layer"

	for l in $order; do
		if is_candle "$l"; then continue; fi
		d=layers/$l
		if [ -d $d/root ]; then
			(cd $d/root && find . -type f) | while read -r f; do put "$d/root/$f" "${f#./}"; done
		fi
		while read -r f n; do put "$tmp/$l/$n" "$n"; done <"$tmp/$l.list"
		# scripts
		for f in $d/user/*; do
			case $f in *.wa) continue ;; esac
			[ ! -f "$f" ] || put "$f" "bin/${f##*/}"
		done
		case $l in */test)
			mkdir -p "$root/test"
			cp layers/posix/test/run.sh "$root/test/"
			for f in $d/*.sh; do
				case $f in */layer.sh | */run.sh) ;; *) put "$f" "test/${f##*/}" ;; esac
			done ;;
		esac
		# the source, but not the root's files, which are in the root already, or the tests, which are a layer of their own
		mkdir -p "$root/src/$l"
		(cd $d && find . -type f ! -path './root/*' ! -path './test/*') | while read -r f; do
			mkdir -p "$(dirname "$root/src/$l/$f")"
			cp "$d/$f" "$root/src/$l/$f"
		done
		(load "$l"; build)
		init=$(get "$l" init)
		[ -z "$init" ] || echo "$init" >"$root/etc/waxos/init"
		# wick has no use for tests
		case $l in */test) ;; *) list_of ;; esac
	done
	find "$root/bin" -type f -exec chmod +x {} +
	set --
	for l in $order; do
		if is_candle "$l"; then set -- "$@" "$l"; fi
	done
	if [ $# -gt 0 ]; then
		tars=$(sh layers/waxwing/user/wick -r "$root" build -c "$recipes" -s out/src -o out/candles "$@")
		sh layers/waxwing/user/wick -r "$root" add $tars
		run=$(get "${layer%%+*}" run)
		[ -z "$run" ] || echo "$run" >"$root/etc/waxos/init"
	fi
done
rm -r "$tmp"
