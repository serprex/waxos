# QuickJS's own tests, a few at a time, & own.mjs, which has what they leave out
tools="$tools posix-xsi"
build() {
	for i in 0 1 2 3; do
		mkdir $i
		cp -R ../quickjs-$version/tests $i/
		(cd $i && sh ../some.sh $i) >$i.out 2>&1 || echo "part $i ended with $?" >>$i.out &
	done
	wait
	cat ?.out
	[ -z "$(cat ?.out)" ]
	timeout 20 qjs own.mjs a "b c"
	printf '[1,2n].map(String)\n.quit\n' | timeout 20 qjs -i | grep -q '1.*2'
}
