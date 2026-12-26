# the posix layer's tests
needs=posix
init='sh /test/run.sh'
# retest tries the regexes for re.sh, wasitest tries WASI calls for wasi.sh, badcall wrong ones
wa='
layers/posix/test/retest.wa test/retest
layers/posix/test/wasitest.wa test/wasitest
layers/posix/test/badcall.wa test/badcall
'
# awk.sh runs wawk's own tests
build() { cp -R layers/wawk/test "$root/test/wawk"; }
