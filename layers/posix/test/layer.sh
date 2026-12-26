# the posix layer's tests
needs=posix
init='sh /test/run.sh'
# retest tries the regexes for re.sh, wasitest tries WASI calls for wasi.sh, badcall wrong ones.
# module, table & vector are for the sh of that name
wa='
layers/posix/test/retest.wa test/retest
layers/posix/test/wasitest.wa test/wasitest
layers/posix/test/badcall.wa test/badcall
layers/posix/test/module.wa test/module
layers/posix/test/table.wa test/table
layers/posix/test/vector.wa test/vector
'
# awk.sh runs wawk's own tests
build() {
	cp -R layers/wawk/test "$root/test/wawk"
	cp layers/posix/test/module.txt "$root/test"
}
