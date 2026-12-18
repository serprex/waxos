mkdir -p realpath.d/e
: >realpath.d/f
ln -s ../f realpath.d/e/l
ln -s realpath.loop realpath.loop
here=$(pwd -P)
filt="sed 's|^$here||'"
ok 0 '/realpath.d/f\n' realpath realpath.d/e/l
ok 0 '/realpath.d\n' realpath realpath.d/e/..
ok 0 '/realpath.d/new\n' realpath realpath.d/new
ok 0 '/realpath.d/f\n/realpath.d/e\n' realpath realpath.d/./f realpath.d//e/
filt=
ok 0 '/\n' realpath /
bad 1 '' realpath -e realpath.d/new
bad 1 '' realpath realpath.d/no/new
bad 1 '' realpath realpath.loop
bad 2 '' realpath
