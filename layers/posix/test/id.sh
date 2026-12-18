ok 0 '0\n' id -u
ok 0 'root\n' id -un
ok 0 '0\n' id -g
ok 0 'root\n' id -gn
ok 0 '0\n' id -ur
bad 2 '' id -n
bad 1 '' id nosuchuser
