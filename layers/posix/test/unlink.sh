: >unlink.a
mkdir unlink.d
ok 0 '' unlink unlink.a
ok 1 '' test -e unlink.a
bad 1 '' unlink unlink.a
bad 1 '' unlink unlink.d
bad 2 '' unlink
