#!/bin/sh
# Builds layers: each one's root dir, with all the files it has in waxos, in out/waxos/LAYER/root
#   ./build.sh LAYER ..
# On Linux that's done in waxos itself, by boot/k1.sh, with nothing built before. There wa, the assembler, & wawk, which is the awk used here, are
# built from nothing by boot/.
#   BUILD=node ./build.sh ..    with waxos in node, through boot/js/node.sh. That still works when a change to kernel/ or jit/ breaks k1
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
#   the source   at /src/LAYER, so waxos can rebuild the tools
set -e
cd "$(dirname "$0")"
[ $# -gt 0 ] || { echo "usage: build.sh LAYER .." >&2; exit 2; }
roots=$PWD/out/waxos
# only waxos has this dir. There, the self layer's waxrun runs the tools
if [ -d /etc/waxos ]; then host=/bin/waxrun boot=/tmp/boot
elif [ "$BUILD" = node ]; then exec sh boot/js/node.sh sh build.sh "$@"
else exec sh boot/k1.sh sh build.sh "$@"; fi

# reads a layer's layer.sh. Use it in a subshell, so one layer's settings don't reach another
load() {
	needs= tools= wa= init=
	build() { :; }
	. "layers/$1/layer.sh"
}
# prints one setting of a layer: get LAYER NAME
get() { (load "$1"; eval "printf '%s\n' \"\$$2\""); }

# sets order to the layers that go in a root, each after those it needs
add() {
	case " $order " in *" $1 "*) return ;; esac
	[ -f "layers/$1/layer.sh" ] || { echo "build.sh: no layer $1" >&2; exit 1; }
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
		for n in $(get "$l" tools); do plan "$n" "$2 $1"; done
	done
	todo="$todo $1"
}
for layer in "$@"; do plan "$layer" ""; done

sh boot/boot.sh "$host" "$boot"
PATH=$boot/path:$PATH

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
	for f in layers/$l/user/*.wa; do
		[ -f "$f" ] || continue
		n=${f##*/}
		echo "$f bin/${n%.wa}"
	done >"$tmp/$l.list"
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
	mkdir -p "$root/tmp" "$root/bin" "$root/lib" "$root/src" "$root/etc/waxos"
	order=
	add "$layer"

	for l in $order; do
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
		# the source, but not the root's files, which are in the root already
		mkdir -p "$root/src/$l"
		(cd $d && find . -type f ! -path './root/*') | while read -r f; do
			mkdir -p "$(dirname "$root/src/$l/$f")"
			cp "$d/$f" "$root/src/$l/$f"
		done
		(load "$l"; build)
		init=$(get "$l" init)
		[ -z "$init" ] || echo "$init" >"$root/etc/waxos/init"
	done
	chmod +x "$root"/bin/*
done
rm -r "$tmp"
