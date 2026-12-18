ln -s target readlink.l
: >readlink.f
ok 0 'target\n' readlink readlink.l
ok 0 'target' readlink -n readlink.l
bad 1 '' readlink readlink.f
bad 1 '' readlink nosuch
bad 2 '' readlink
