# yash's own tests of POSIX, less those that need a terminal. differs.txt has those known to fail. On Linux yash fails none:
#   ppid        uses ps -o ppid= PID, which isn't POSIX
#   tilde       root's home is /, & ~root/ is / then, not //
sh=/bin/yash	# or /bin/sh, which has them test wash
build() {
	cd ../yash-$version/tests
	# with & they would start with INT & QUIT ignored
	ls *-p.tst | while read -r t; do grep -q %REQUIRETTY% $t || echo $t; done |
		xargs -n 1 -P 8 sh -c 'timeout 60 /bin/yash ./run-test.sh "$0" "$1" </dev/null 2>/dev/null || echo "$1: it did not get to its end"' $sh >ends
	{ cat ends; cat *.trs | sed -n 's/^%%% ERROR\[[A-Z_]*\]: //p'; } | sort >fails
	echo "$(cat *.trs | grep -c '^%%% OK') passed"
	diff ../../test/differs.txt fails
}
