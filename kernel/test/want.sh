# Runs what test.sh's kernels do in node without k1, so that V8 says what's right
#   sh kernel/test/want.sh DIR      DIR is test.sh's, whole. From the top dir, with WAXBIN as test.sh has it
t=$1
# root NAME: NAME.tar, whose /bin is NAME/bin. Commands start there too
root() {
	mkdir "$t/$1.root"
	ln -s "$t/$1/bin" "$t/$1.root/bin"
	tar --format=ustar -cf "$t/$1.tar" -C "$t/$1.root" .
}
boot/js/host.js wa layers/os/init.wa "$t/os.wasm" || exit
root prog
# lists LIST: each line by itself, so many can run at a time. What line N says goes in LIST.out/N
for list in slow shake; do
	awk '{ printf "%05d %s\n", NR, $0 }' "$t/$list" |
		xargs -P 8 -L 1 sh -c 't=$1 o=$1/$2.out/$3; shift 3; node js/node.js -r "$t/prog/bin" "$t/prog.tar" "$@" </dev/null >"$o" 2>&1' sh "$t" $list
done
# JS can't tell what type a func has, so node runs these
awk '/^link-test (othertype|hosttype)$/ { printf "%05d\n", NR }' "$t/shake" | while read -r n; do
	printf "1\nlink-test: this func has another type\n" >"$t/shake.out/$n"
done
# js/ has no fork
awk '/^fork-test/ { printf "%05d\n", NR }' "$t/shake" | while read -r n; do
	printf '8\n1\n7\n1\n1\n5\n40\n45150\n1\n2\n2\n4\n0\n0\n6\n41\n545678\n1\n1\n5\n6\n0\n6\n1\n1\n7\n1\n1\n3\n6\n41\n45178\n1\n1\n5\n6\n0\n6\n1\n6\n100\n4\n0\n' >"$t/shake.out/$n"
done
# nor threads
awk '/^thread-test/ { printf "%05d %s\n", NR, $2 $3 }' "$t/shake" | while read -r n k; do
	case $k in
	o) printf '0\n40\n6\n73\n73\n6\n73\n73\nthread-test: wasm trap: out of bounds memory access\n1\n0\nthread-test: wasm trap: unaligned atomic\n1\nthread-test: wasm trap: out of bounds memory access\n1\n30\n28\n28\n' ;;
	c) printf '80000\n10000\n' ;;
	w | l) echo 4000 ;;
	i) printf '4000\n4000\n1\n2\n2\n1\n2\n2\n0\n30\nthread-test: wasm trap: out of bounds memory access\n1\nthread-test: wasm trap: unaligned atomic\n1\n' ;;
	j) echo 100 ;;
	g) echo 81 ;;
	e0) printf '3\n3\n3\n' ;;
	e1) for i in 1 2 3; do printf 'thread-test: wasm trap: unreachable\n1\n'; done ;;
	e2) printf '5\n5\n5\n' ;;
	e3) printf '137\n137\n137\n' ;;
	esac >"$t/shake.out/$n"
	echo 0 >>"$t/shake.out/$n"
done
# those of main, which change files, so it's one after another
cp -R "$t/main" "$t/files"
root files
{ cat "$t/list" "$t/twice" "$t/twice" "$t/many"; echo main-test g; cat "$t/own"; } | while read -r l; do
	case $l in
	cut) echo "cut: length out of bounds" ;;
	nothing) echo "nothing: not found" ;;
	"multi-test n") printf '1\n1\n' ;;	# node runs out of stack
	"main-test g") echo 1 ;;	# node has more memory
	"main-test d") echo 100000 ;;	# too deep for node
	"wa one.wa >red" | "wa two.wa  "*) ;;
	red) [ -z "$red" ] && echo one || echo two; red=1 ;;
	*none*) echo "k1: none: error 44" ;;
	red2) echo "red2: not found" ;;
	*"/bin") echo "k1: /bin: error 31" ;;
	*) node js/node.js -r "$t/files/bin" "$t/files.tar" $l </dev/null 2>&1 ;;
	esac
done >"$t/want"
exit 0
