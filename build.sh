#!/bin/sh
# Builds layers: each one's root dir, with all the files it has in waxos, in out/waxos/LAYER/root. LAYER can be a candle too: a package, see
# candles/docs/candle.md. Its root is waxwing with it installed, & if its recipe has a run, that's what waxos runs when it's given no command
#   ./build.sh [LAYER ..]    waxwing if none is given. sqlite+fetch is waxwing with both candles, which starts as sqlite does
#   CANDLES=DIR ./build.sh ..    has the recipes in DIR too, a whole path, as candles/ of github.com/serprex/chandlery. run.sh & seed.sh take it too
#   ./build.sh -s CANDLE ..  only gets the sources of candles & their tests
# On Linux it gets those, & has boot/k1.sh run this again in waxos, with nothing built before. There k1build builds the layers, & wick the candles.
#   BUILD=node ./build.sh ..    with waxos in node, its kernel as wasm
# run.sh boots a root in QEMU, & js/build.sh a web page.
#
# A layer is a dir in layers/ with a file named layer. boot/k1build.wa says what's in it, & what else of the dir goes in the root.
# From posix up a root has this script, & what of boot/ it takes, so there waxos can rebuild the layers it has: cd /src/waxos && sh build.sh LAYER ..
# LAYER/test is a layer too, in layers/LAYER/test: it needs LAYER, & its init runs LAYER's tests.
#   ./run.sh -l posix/test                        runs the posix layer's tests
#   ./run.sh -l posix/test+posix-xsi/test         runs those of both on posix-xsi. A later layer's test replaces one with the same name
set -e
cd "$(dirname "$0")"
only=
if [ "$1" = -s ]; then only=1; shift; fi
[ $# -gt 0 ] || set -- waxwing
roots=$PWD/out/waxos
# only waxos has this dir
if [ -d /etc/waxos ]; then waxos=1; else waxos=; fi

# recipes of candles: those in candles/, & in $CANDLES if that's set. They're copied to one dir, as waxos sees only this one
recipes=$PWD/out/recipes
if [ -z "$waxos" ]; then
	rm -rf "$recipes"
	mkdir -p out
	cp -R candles "$recipes"
	for d in ${CANDLES:+"$CANDLES"/*}; do
		n=${d##*/}
		[ -f "$d/candle.sh" ] || [ -f "$d/test/candle.sh" ] || continue
		[ ! -e "$recipes/$n" ] || { echo "build.sh: $n is in candles/ too" >&2; exit 1; }
		cp -R "$d" "$recipes/$n"
	done
elif [ ! -d "$recipes" ]; then recipes=/src/candles; fi

is_candle() { [ -f "$recipes/$1/candle.sh" ]; }
# prints one setting of a candle: get CANDLE NAME. In a subshell, so they don't reach another
get() {
	(
		needs= tools= version= source= run= from=
		. "$recipes/$1/candle.sh"
		[ -z "$from" ] || source=${source:-$(source=; . "$recipes/$from/candle.sh"; echo "$source")}
		eval "printf '%s\n' \"\$$2\""
	)
}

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
if [ -z "$waxos" ]; then
	if [ "$only" ]; then
		for n in "$@"; do
			is_candle "$n" || is_candle "$n/test" || { echo "build.sh: no candle $n" >&2; exit 1; }
			fetch "$n"
			fetch "$n/test"
		done
		exit
	fi
	for layer in "$@"; do
		for n in $(echo "$layer" | tr + ' '); do fetch "$n"; done
	done
	exec ./boot/k1.sh sh build.sh "$@"
fi

# k1.sh's tape has built k1build. A booted root has only its source, & wa
if ! command -v k1build >/dev/null; then
	mkdir -p /tmp/boot
	wa boot/k1build.wa /tmp/boot/k1build
	chmod +x /tmp/boot/k1build
	PATH=/tmp/boot:$PATH
fi

# sets layers & candles to what goes in a root, as asked for. k1build adds what layers need
add() {
	if ! is_candle "$1"; then layers="$layers $1"; return; fi
	case " $candles " in *" $1 "*) return ;; esac
	for n in $(get "$1" needs); do add "$n"; done
	candles="$candles $1"
}
# waxwing's layer.sh copies them
export recipes
waxwing=" $(k1build -n waxwing | sed -n 's/^layer //p' | tr '\n' ' ')"
for layer in "$@"; do
	layers= candles=
	for n in $(echo "$layer" | tr + ' '); do add "$n"; done
	# candles go on waxwing, unless one needs a layer that's not in it, as p9, which has an os of its own
	on=waxwing
	for n in $layers; do case $waxwing in *" $n "*) ;; *) on= ;; esac; done
	[ -z "$candles" ] || layers="$on $layers"
	out=$roots/$layer
	root=$out/root
	rm -rf "$root"
	mkdir -p "$root"
	# for tape.sh: k1 finds the os by the first, & needs the layer files of the second
	echo $layers >"$out/layers"
	k1build -n $layers >"$out/steps"
	k1build "$root" $layers
	[ -n "$candles" ] || continue
	# they're built in waxwing, whatever they go on
	in=$root
	if [ -z "$on" ]; then
		in=$out/waxwing/root
		rm -rf "$out/waxwing"
		mkdir -p "$in"
		k1build "$in" waxwing
	fi
	# what wick needs. find & the like only look there
	for t in box deflate inflate sha256 ustar; do cp "$in/bin/$t" /bin/; done
	tars=
	# NAME/test is a candle too, if NAME's test leaves files. wick test makes it
	for n in $candles; do
		case $n in */test) do=test ;; *) do=build ;; esac
		tars="$tars $(sh layers/waxwing/user/wick -r "$in" $do -c "$recipes" -s out/src -o out/candles "${n%/test}")"
	done
	[ -n "$on" ] || rm -r "$out/waxwing"
	sh layers/waxwing/user/wick -r "$root" add $tars
	n=${layer%%+*}
	run=$(if is_candle "$n"; then get "$n" run; fi)
	[ -z "$run" ] || echo "$run" >"$root/etc/waxos/init"
done
