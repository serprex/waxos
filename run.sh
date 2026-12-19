#!/bin/sh
# Builds waxos & boots it in QEMU, with the serial console on this terminal.
#   ./run.sh                       the posix layer, & its sh
#   ./run.sh -l LAYER              pick a layer. See layers/ & plans/POSIX.md
#   ./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status
#   ./run.sh -n                    only build: the root is in target/waxos/LAYER/root
#   ./run.sh -w                    only build the web page, in target/web/LAYER/site. Needs no QEMU, & posix no cargo
#   ./run.sh -w -l posix -l lua    a web page with a menu of layers. The first is the default, & names the dir
#   ./run.sh -b ..                 build with nothing but waxhost, see layers/base/boot. Slower, & gives the same files
#   STRACE=1 ./run.sh ..           log each syscall waxhost makes
#   QEMUFLAGS=.. ./run.sh ..       more flags for QEMU, as -monitor or -s
# A layer is a dir in layers/ with a layer.conf:
#   needs a b    layers put in first; a later layer can replace their files
#   build a b    layers with tools it's built with. They're built first, in roots of their own, & don't go in the image
#   init cmd     what waxhost runs when it's given no command, kept in /etc/waxos/init
#   ext .wasm    the extension the tools get in /bin (the top layer's is used), none by default
# Of each layer, in the initrd:
#   root/        as is, at /
#   user/*.wa    built with wawk's assembler to /bin, user/*.wat with wasm-tools; scripts (#!) go as they are
#   build.sh     run with the root, the extension & the dir that has each layer's root, for other files the layer makes
#   the source   at /src/LAYER, so waxos can rebuild the tools
set -e
cd "$(dirname "$0")"
layers=
build_only=
web=
boot=
while getopts bl:nw o; do
	case $o in
	l) case " $layers " in *" $OPTARG "*) ;; *) layers="$layers $OPTARG" ;; esac ;;
	n) build_only=1 ;;
	w) web=1 ;;
	b) boot=1 ;;
	*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))
layers=${layers:-posix}
layers=${layers# }
layer=${layers%% *}
more=${layers#"$layer"}
[ -z "$more" ] || [ -n "$web" ] || { echo "run.sh: only -w takes more than one layer" >&2; exit 2; }

# the layers in the order they go in, each after those it needs
order=
add() {
	case " $order " in *" $1 "*) return ;; esac
	[ -f "layers/$1/layer.conf" ] || { echo "run.sh: no layer $1" >&2; exit 1; }
	for n in $(sed -n 's/^needs //p' "layers/$1/layer.conf"); do add "$n"; done
	order="$order $1"
}
add "$layer"

# then the layers with the tools to build those. WAXBUILD has the ones being built now
case " $WAXBUILD " in *" $layer "*) echo "run.sh: $layer is needed to build itself:$WAXBUILD" >&2; exit 1 ;; esac
for l in $order; do
	for n in $(sed -n 's/^build //p' "layers/$l/layer.conf"); do
		WAXBUILD="$WAXBUILD $layer" sh ./run.sh ${web:+-w} ${boot:+-b} -l "$n"
	done
done
ext=$(sed -n 's/^ext //p' "layers/$layer/layer.conf")

if [ -n "$web" ]; then
	out=target/web/$layer
else
	cargo build --release -q -p waxhost --target x86_64-unknown-linux-musl
	cargo build --release -q -p waxkernel --target x86_64-unknown-none
	out=target/waxos/$layer
fi
root=$out/root
rm -rf $root
mkdir -p $root/tmp $root/bin $root/lib $root/src $root/etc/waxos
[ -n "$web" ] || strip -o $root/waxhost target/x86_64-unknown-linux-musl/release/waxhost

if [ -n "$boot" ]; then
	# -w hasn't built it above
	[ -z "$web" ] || cargo build --release -q -p waxhost --target x86_64-unknown-linux-musl
	host=$PWD/target/x86_64-unknown-linux-musl/release/waxhost
	boot=$PWD/target/boot
	sh layers/base/boot/boot.sh "$host" "$boot"
	PATH=$boot/path:$PATH
fi
# builds .wa file $1 to $2
wa() {
	LC_ALL=C awk -f wawk/rt/make.awk "$1" "$2"
	# make.awk also writes a .d file for ninja
	rm -f "$2.d"
}
# builds .wat file $1 to $2
wat() {
	if [ -n "$boot" ]; then WAXBIN=$boot/bin "$host" wat <"$1" >"$2"; else wasm-tools parse "$1" -o "$2"; fi
}
# waits for what's being built, & stops if one failed
jobs=
njobs=0
finish() {
	for j in $jobs; do wait "$j"; done
	jobs=
	njobs=0
}

# puts file f at dest, saying so when it replaces another layer's
put() {
	[ -e "$2" ] && echo "run.sh: $l replaces ${2#$root}" >&2
	mkdir -p "$(dirname "$2")"
	cp "$1" "$2"
}
for l in $order; do
	d=layers/$l
	if [ -d $d/root ]; then
		(cd $d/root && find . -type f) | while read -r f; do put "$d/root/$f" "$root/${f#./}"; done
	fi
	for f in $d/user/*; do
		[ -f "$f" ] || continue
		n=$(basename "$f")
		case $n in
		*.wa)
			n=${n%.wa}
			[ -e "$root/bin/$n$ext" ] && echo "run.sh: $l replaces /bin/$n$ext" >&2
			wa "$f" "$root/bin/$n$ext" &
			jobs="$jobs $!"
			njobs=$((njobs + 1))
			[ $njobs -lt 8 ] || finish
			;;
		*.wat)
			n=${n%.wat}
			[ -e "$root/bin/$n$ext" ] && echo "run.sh: $l replaces /bin/$n$ext" >&2
			wat "$f" "$root/bin/$n$ext"
			;;
		# a script starts with #!
		*) put "$f" "$root/bin/$n" ;;
		esac
	done
	finish
	# the source, but not the root's files, which are in the root already
	mkdir -p $root/src/$l
	(cd $d && find . -type f ! -path './root/*') | while read -r f; do
		mkdir -p "$(dirname "$root/src/$l/$f")"
		cp "$d/$f" "$root/src/$l/$f"
	done
	if [ -f $d/build.sh ]; then sh $d/build.sh "$root" "$ext" "${out%/*}"; fi
	init=$(sed -n 's/^init //p' $d/layer.conf)
	if [ -n "$init" ]; then echo "$init" >$root/etc/waxos/init; fi
done
chmod +x $root/bin/*
# only its root is wanted to build another layer
[ -z "$WAXBUILD" ] || exit 0
if [ -n "$web" ]; then
	# the menu's other layers are built as pages too, for their archives
	for l in $more; do sh ./run.sh -w ${boot:+-b} -l "$l"; done
	site=$out/site
	rm -rf $site
	mkdir -p $site
	# all but node.js, which is for the tests
	cp web/index.html web/page.js web/sw.js web/boot.js web/worker.js web/kernel.js web/fs.js web/proc.js $site/
	tar --format=ustar -C $root -czf $site/$layer.tar.gz .
	for l in $more; do cp target/web/$l/site/$l.tar.gz $site/; done
	# what the menu has
	printf '%s\n' $layer $more >$site/layers
	echo "$site: serve it with any web server, as python3 -m http.server -d $site"
	exit 0
fi
tar --format=ustar -C $root -cf $out/initrd.tar .
[ -n "$build_only" ] && exit 0

append="${STRACE:+strace}"
if [ $# -gt 0 ]; then
	# the kernel splits what follows -- on spaces, with '..' quoting
	append="$append --"
	for a in "$@"; do append="$append '$a'"; done
fi
accel="-accel kvm -cpu host"
[ -w /dev/kvm ] || accel="-cpu max"
set +e
qemu-system-x86_64 $accel $QEMUFLAGS -m 2G -no-reboot -display none -serial stdio \
	-device isa-debug-exit,iobase=0xf4,iosize=1 \
	-kernel target/x86_64-unknown-none/release/waxkernel -initrd $out/initrd.tar -append "$append"
st=$?
# isa-debug-exit makes QEMU exit with (status << 1) | 1
[ $((st & 1)) = 1 ] && st=$((st >> 1))
exit $st
