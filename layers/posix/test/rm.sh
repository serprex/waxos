: >rm.a
mkdir -p rm.d/e
: >rm.d/e/f
ok 0 '' rm rm.a
ok 1 '' test -e rm.a
bad 1 '' rm rm.a
ok 0 '' rm -f rm.a
bad 1 '' rm rm.d
ok 0 '' rm -r rm.d
ok 1 '' test -e rm.d
ok 0 '' rm -f
bad 2 '' rm
: >rm.i
printf 'n\n' | bad 0 '' rm -i rm.i
ok 0 '' test -e rm.i
printf 'y\n' | bad 0 '' rm -i rm.i
ok 1 '' test -e rm.i
# . & .. are refused before anything is looked at; rm.x isn't there
bad 1 '' rm -rf rm.x/..
