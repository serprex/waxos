# a box with only these
mkdir -p b.root/bin b.work/sub
cp /bin/sh /bin/cat /bin/echo /bin/ls /bin/kill b.root/bin/
echo out >secret
echo in >b.work/f
here=$PWD
ok 0 'hi\n' box b.root sh -c 'echo hi'
ok 3 '' box b.root sh -c 'exit 3'
ok 0 '/\n' box b.root sh -c 'pwd'
bad 127 '' box b.root awk 1
bad 126 '' box nosuch sh
bad 126 '' box b.root
bad 1 '' box b.root cat "$here/secret"
bad 1 '' box b.root cat /../../../etc/passwd
ok 0 'bin\ndev\n' box b.root ls /
# a dir that's given is at its own path, & what's above it isn't
ok 0 'in\nin\n' box -d b.work b.root sh -c 'cat f; cat "$1/b.work/f"' sh "$here"
ok 0 "$here/b.work\n" box -d b.work b.root sh -c 'pwd'
ok 0 'b.work\n' box -d b.work b.root ls ..
ok 0 '' box -d b.work b.root sh -c 'echo new >g'
ok 0 'new\n' cat b.work/g
bad 126 '' box -d / b.root sh
# nor can it hide the box's own files, but dirs with none are fine
bad 126 '' sh -c 'cd /bin && box -d . "$1" sh' sh "$here/b.root"
ok 0 "$here\n" box -d . b.root sh -c 'pwd'
# symlinks lead to what's in the box
ln -s "$here/secret" b.work/link
ln -s /bin b.work/bin
bad 1 '' box -d b.work b.root cat link
ok 0 'cat\necho\nkill\nls\nsh\n' box -d b.work b.root ls bin
# nor can it reach other processes
bad 1 '' box b.root kill -0 1
cp /bin/box b.root/bin/
# one made in a box has less, not more: only sub here
bad 1 '' box -d b.work b.root box -d sub / cat ../f
ok 0 'in\n' box -d b.work b.root box -d . / cat f
bad 1 '' box -d b.work b.root box / cat "$here/b.work/f"
# what it has open stays
ok 0 'out\n' box b.root cat <secret
