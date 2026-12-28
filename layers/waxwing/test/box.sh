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
# / gives it nothing, & it starts in its own
ok 0 '/\n' box -d / b.root sh -c pwd
ok 0 '/\n' sh -c 'cd / && box -d . "$1" sh -c pwd' sh "$here/b.root"
bad 1 '' box -d / b.root cat "$here/secret"
bad 126 '' box -v / b.root sh
# nor can it hide the box's own files, but dirs with none are fine
bad 126 '' sh -c 'cd /bin && box -d . "$1" sh' sh "$here/b.root"
ok 0 "$here\n" box -d . b.root sh -c 'pwd'
# more than one dir, at other paths, & read only
mkdir b.more
echo more >b.more/m
ok 0 'more\nin\n' box -v b.more:/a/b -d b.work b.root sh -c 'cat /a/b/m f'
ok 0 '/a/b\n/a\n' box -v b.more:/a/b b.root sh -c 'cd /a/b; pwd -P; cd ..; pwd -P'
ok 0 'more\n' box -v b.more:ro b.root cat "$here/b.more/m"
bad 1 '' box -v b.more:/m:ro b.root sh -c 'echo x >/m/m'
bad 1 '' box -v b.more:/m:ro b.root sh -c 'echo x >/m/new'
ok 0 'more\n' cat b.more/m
ok 0 '' box -v b.more:/m b.root sh -c 'echo x >/m/new'
ok 0 'x\n' cat b.more/new
rm b.more/new
bad 126 '' box -v b.more:/m -v b.work:/m b.root sh
bad 126 '' box -v b.work:/m -v b.work/sub:/n b.root sh
bad 126 '' box -v b.more:/bin b.root sh
# a plain file too, with its own rights, whatever other names it has in the box
cp /bin/rm /bin/mv /bin/ln /bin/chmod /bin/touch b.root/bin/
ok 0 'more\n' box -v b.more/m:/etc/m:ro b.root cat /etc/m
ok 0 'm\n' box -v b.more/m:/etc/m:ro b.root ls /etc
ok 0 'more\n' box -v b.more/m:ro b.root cat "$here/b.more/m"
for c in 'echo x >/etc/m' 'echo x >>/etc/m' 'chmod 600 /etc/m' 'touch /etc/m' 'rm -f /etc/m' 'mv /etc/m /etc/n' 'ln /etc/m /new' 'echo x >/new; mv -f /new /etc/m'; do
	bad 1 '' box -v b.more/m:/etc/m:ro b.root sh -c "$c"
done
ok 0 'x\n' cat b.root/new
rm b.root/new
ok 0 'more\n' cat b.more/m
ok 0 '' box -r -v b.more/m:/etc/m b.root sh -c 'echo rw >/etc/m'
ok 0 'rw\n' cat b.more/m
bad 1 '' box -r -v b.more/m:/etc/m b.root rm -f /etc/m
ln b.more/m b.root/etc/other
bad 1 '' box -r -v b.more/m:/etc/m b.root sh -c 'echo x >/etc/other'
ok 0 '' box -v b.more/m:/etc/m:ro b.root sh -c 'echo more >/etc/other'
ok 0 'more\n' cat b.more/m
rm b.root/etc/other
# in a dir that's given it's there already
ok 0 'more\n' box -v b.more:/a -v b.more/m:/a/m:ro b.root cat /a/m
# a symlink to one is seen where the symlink is
ln -s m b.more/l
ok 0 'more\n' box -v b.more/l:ro b.root cat "$here/b.more/l"
rm b.more/l
bad 126 '' box -v b.more/m:/bin/cat b.root sh
bad 126 '' box -v b.more/m:/bin b.root sh
bad 126 '' box -v b.more/m:/etc/m -v b.work/f:/etc/m b.root sh
bad 126 '' box -d b.more/m b.root sh
bad 126 '' box b.more/m sh
bad 126 '' box -v b.more/none:/etc/m b.root sh
# a box in the box can't write to it either
cp /bin/box b.root/bin/
bad 1 '' box -v b.more/m:/etc/m:ro b.root box -v /etc/m:/etc/n / sh -c 'echo x >/etc/n'
ok 0 'more\n' box -v b.more/m:/etc/m:ro b.root box -v /etc/m:/etc/n / cat /etc/n
rm -r b.root/etc b.root/a "b.root/${here#/}" b.root/bin/rm b.root/bin/mv b.root/bin/ln b.root/bin/chmod b.root/bin/touch b.root/bin/box
# with -r root is read only, but not /tmp, which is new each time. Another box in it can't write there either
ok 0 '' box -r b.root sh -c 'echo x >/tmp/x; echo x >/dev/shm/x; echo x >/dev/null'
ok 0 '' box -r b.root sh -c 'ls /tmp; ls /dev/shm/'
ok 1 '' test -e b.root/tmp/x
bad 1 '' box -r b.root sh -c 'echo x >/new'
bad 1 '' box -r b.root sh -c 'echo x >/bin/cat'
ok 0 '' box -r -d b.work b.root sh -c 'echo new >g'
cp /bin/ln /bin/rm /bin/mv /bin/chmod /bin/touch /bin/mkdir /bin/box b.root/bin/
bad 1 '' box -r -d b.work b.root ln /bin/cat cat
bad 1 '' box -r b.root rm /bin/cat
bad 1 '' box -r b.root mv /bin/cat /bin/dog
bad 1 '' box -r b.root chmod 600 /bin/cat
bad 1 '' box -r b.root touch /bin/cat
bad 1 '' box -r b.root mkdir /new
bad 1 '' box -r b.root box / sh -c 'echo x >/new'
bad 1 '' box -v b.more:/m:ro b.root box -v /m:/n / sh -c 'echo x >/n/new'
# one with other names too, by the one that's in a dir it can write to
ln b.root/bin/echo b.more/echo
ok 0 '' box -r -v b.more:/m b.root chmod 700 /m/echo
rm b.more/echo b.root/bin/ln b.root/bin/rm b.root/bin/mv b.root/bin/chmod b.root/bin/touch b.root/bin/mkdir b.root/bin/box
# it can start in /tmp
(cd /tmp && ok 0 '/tmp\n' box -r -d . "$here/b.root" sh -c pwd)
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
# the screen & sound are only for a box that may have them, & one made in it gets no more
cat >dev.c <<'C'
#include <errno.h>
#include <stdio.h>
#include <waxos/screen.h>
#include <waxos/sound.h>
int main(void) {
	int s = waxos_screen(8, 8, 0) == -1 && errno == EACCES;
	printf("%d %d\n", !s, !(waxos_sound(8000, 1, 800, 0) == -1 && errno == EACCES));
}
C
c17 -o b.root/bin/dev dev.c
ok 0 '0 0\n' box b.root dev
ok 0 '1 0\n' box -s b.root dev
ok 0 '0 1\n' box -a b.root dev
ok 0 '1 1\n' box -as b.root dev
ok 0 '0 1\n' box -a b.root box -as / dev
# a headless one isn't the machine's, so any box may have it
ok 0 '1 1\n' headless box b.root dev
# of ptys it only sees the one it was started on, & those made in it
cp /bin/pty /bin/tty b.root/bin/
ok 0 'hi\n' pty box b.root sh -c 'tty >t; read -r t <t; echo hi >$t'
ok 0 'hi\n' box b.root pty sh -c 'tty >t; read -r t <t; echo hi >$t'
ok 0 'hi\n' pty sh -c 'pty sh -c "echo hi >$(tty)"'
ok 0 'none\n' pty sh -c 'pty box b.root sh -c "echo hi >$(tty)" 2>/dev/null >e.out || echo none'
# a pty's mode can be changed where / is read only, be it from outside or made in the box. Other devices' can't
ok 0 'is n\nis y\n' pty box -r / sh -c 'mesg n; mesg; mesg y; mesg'
ok 0 'is n\nis y\n' box -r / pty sh -c 'mesg n; mesg; mesg y; mesg'
bad 1 '' box -r / chmod 666 /dev/null
bad 1 '' box -r / chmod 755 /dev/pts
# fuser finds who uses a file in the new /tmp
ok 0 '1\n' box -r / sh -c 'echo >/tmp/f; sleep 2 </tmp/f & sleep .3; fuser /tmp/f 2>/dev/null | wc -w'
# where / is read only, a device's or fifo's mode can't be changed through an open fd either, but they can be written to
bad 1 '' box -r / sh -c 'chmod 666 /dev/fd/3 3</dev/null'
ok 0 '' box -r / sh -c 'echo x >/dev/null'
ok 1 'is n\n' pty box -r / sh -c 'chmod 600 /dev/fd/3 3<"$(tty)"; mesg'
mkfifo b.root/fifo
cp /bin/chmod b.root/bin/
bad 1 '' box -r b.root sh -c 'exec 3<>/fifo; chmod 600 /dev/fd/3'
ok 0 'hi\n' box -r b.root sh -c 'exec 3<>/fifo; echo hi >&3; read -r a <&3; echo $a'
ok 0 '' box b.root sh -c 'exec 3<>/fifo; chmod 600 /dev/fd/3'
rm b.root/fifo
# with -t there's a new dir, over what root has. What's given can be in it
mkdir -p b.home/a b.home/b
echo a >b.home/a/f
echo b >b.home/b/f
ok 0 '.\n..\n' box -r -t "$here" / ls -a "$here"
ok 0 'a\na\nnew\n' box -r -t "$here/b.home" -d b.home/a / sh -c 'ls ..; cat f; echo new >g; cat g'
ok 0 'new\n' cat b.home/a/g
bad 1 '' box -r -t "$here/b.home" -d b.home/a / cat ../b/f
bad 1 '' box -r -t "$here/b.home" -d b.home/a / sh -c 'echo x >/new'
bad 1 '' box -r -t "$here/b.home" -v b.home/a:ro / sh -c 'echo x >"$1/b.home/a/h"' sh "$here"
ok 0 '' box -r -t "$here/b.home" / sh -c 'echo x >"$1/b.home/x"' sh "$here"
ok 0 'a\nb\n' ls b.home
# one in the box can hide more, but not see what's hidden
ok 0 '.\n..\n' box -r -t "$here/b.home" -d b.home/a / box -r -t "$here/b.home" / ls -a "$here/b.home"
bad 1 '' box -r -t "$here/b.home" -d b.home/a / box -r / cat "$here/b.home/b/f"
# without it a dir in / is as read only as that. It says so, unless that's what was asked for. This one isn't in /tmp, as -r has a new one
ro=/box.test
mkdir "$ro"
echo a >"$ro/f"
bad 126 '' box -r -d "$ro" / sh
bad 126 '' box -r -v "$ro" / sh
ok 0 'a\n' box -r -v "$ro:ro" / cat "$ro/f"
ok 0 'a\n' box -d "$ro" / cat f
ok 0 'a\n' box -r -t "$ro" -v "$ro/f" / cat "$ro/f"
rm -r "$ro"
