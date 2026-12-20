#!/bin/sh
# Builds layers: each one's root dir, with all the files it has in waxos, in target/waxos/LAYER/root
#   ./build.sh [-b] LAYER ..
#   -b    build with nothing but waxhost, see boot/. Slower, & gives the same files
# run.sh makes an initrd of a root, & web/build.sh a web page.
#
# A layer is a dir in layers/ with a layer.sh, which sets any of:
#   needs='a b'    layers that go in the root first; a later layer can replace their files
#   tools='a b'    layers it's built with. They're built first, in roots of their own, & don't go in this one
#   waxhost=1      build() runs waxhost, so build that first
#   wa='src dest'  .wa files to build, one a line: the source from the top dir, & where it goes in the root
#   init='cmd'     what waxhost runs when it's given no command, kept in /etc/waxos/init
#   build() { }    makes any other files. Runs last, from the top dir, with these set, all full paths:
#                  $root the root being made, $out the dir it's in, $roots/LAYER/root another layer's, $host waxhost
# Of each layer, in the root:
#   root/        as is, at /
#   user/*.wa    built with wawk's assembler to /bin; scripts (#!) go as they are
#   the source   at /src/LAYER, so waxos can rebuild the tools
set -e
cd "$(dirname "$0")"
boot=
while getopts b o; do
	case $o in
	b) boot=1 ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -gt 0 ] || { echo "usage: build.sh [-b] LAYER .." >&2; exit 2; }
roots=$PWD/target/waxos
host=$PWD/target/x86_64-unknown-linux-musl/release/waxhost

# reads a layer's layer.sh. Use it in a subshell, so one layer's settings don't reach another
load() {
	needs= tools= waxhost= wa= init=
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
need_host=$boot
plan() {
	case " $2 " in *" $1 "*) echo "build.sh: $1 is needed to build itself:$2" >&2; exit 1 ;; esac
	case " $todo " in *" $1 "*) return ;; esac
	order=
	add "$1"
	for l in $order; do
		[ -z "$(get "$l" waxhost)" ] || need_host=1
		for n in $(get "$l" tools); do plan "$n" "$2 $1"; done
	done
	todo="$todo $1"
}
for layer in "$@"; do plan "$layer" ""; done

[ -z "$need_host" ] || cargo build --release -q -p waxhost --target x86_64-unknown-linux-musl
if [ -n "$boot" ]; then
	sh boot/boot.sh "$host" target/boot
	PATH=$PWD/target/boot/path:$PATH
fi

# Builds the .wa files in a list of "src dest" lines. One awk builds many, & 8 of them run at once
assemble() {
	awk '
		# the size of file f & all it includes
		function size(f,   dir, line, a, n) {
			if (f in sizes) return sizes[f]
			dir = f
			sub(/[^\/]*$/, "", dir)
			while ((getline line < f) > 0) {
				n += length(line) + 1
				if (line ~ /^include "/) {
					split(line, a, "\"")
					n += size(dir a[2])
				}
			}
			close(f)
			return sizes[f] = n + 0
		}
		{ args[NR] = $0; left[NR] = size($1) }
		# largest first, each to the batch with the least so far
		END {
			for (k = 1; k <= NR; k++) {
				f = 0
				for (i in left) if (!f || left[i] > left[f]) f = i
				m = 1
				for (i = 2; i <= 8; i++) if (sum[i] + 0 < sum[m] + 0) m = i
				sum[m] += left[f]
				batch[m] = batch[m] " " args[f]
				delete left[f]
			}
			for (i = 1; i <= 8; i++) if (i in batch) print batch[i]
		}
	' "$1" >"$1.batches"
	jobs=
	while read -r args; do
		LC_ALL=C awk -f layers/wawk/make.awk $args &
		jobs="$jobs $!"
	done <"$1.batches"
	# stops if one failed
	for j in $jobs; do wait "$j"; done
}

# puts file $1 at $2 in the root, saying so when it replaces another layer's
put() {
	[ -e "$root/$2" ] && echo "build.sh: $l replaces /$2" >&2
	mkdir -p "$(dirname "$root/$2")"
	cp "$1" "$root/$2"
}

for layer in $todo; do
	out=$roots/$layer
	root=$out/root
	# built .wa files wait here, in a dir for each layer. Relative, as awk is given these paths split on spaces
	tmp=target/waxos/$layer/wa
	rm -rf "$root" "$tmp"
	mkdir -p "$root/tmp" "$root/bin" "$root/lib" "$root/src" "$root/etc/waxos" "$tmp"
	order=
	add "$layer"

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
	rm -r "$tmp"
done
