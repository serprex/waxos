mkdir -p rmdir.a/b/c rmdir.e
: >rmdir.e/f
ok 0 '' rmdir -p rmdir.a/b/c
ok 1 '' test -e rmdir.a
bad 1 '' rmdir rmdir.e
bad 1 '' rmdir rmdir.e/f
bad 1 '' rmdir nosuch
bad 2 '' rmdir
