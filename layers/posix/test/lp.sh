# a spool of its own on Linux, & the real one in waxos
if [ -d /etc/waxos ]; then spool=/var/spool/lp; else spool=$root/var/spool/lp; fi
had=$(ls "$spool" 2>/dev/null)
printf 'one\n' >p1
printf 'two\n' >p2
filt="sed 's/lp-[0-9]*/lp-N/'"
ok 0 'request id is lp-N (1 file)\n' lp -o nobanner p1
printf 'in\n' | ok 0 'request id is lp-N (3 files)\n' lp -c -n 2 -o nobanner -o other p1 - p2
filt=
ok 0 '' lp -s -t 'my title' p1
bad 1 '' lp -s -o nobanner nofile p2
bad 1 '' lp nofile
bad 1 '' lp -d other p1
bad 1 '' env LPDEST=other PRINTER=lp lp p1
ok 0 '' env LPDEST=lp PRINTER=other lp -s -o nobanner p1
bad 2 '' lp -n 0 p1
bad 2 '' lp -Z p1
new=$(ls "$spool" | sort -t - -k 2n | while read -r f; do case "
$had
" in *"
$f
"*) ;; *) echo "$f" ;; esac; done)
set -- $new
ok 0 '5\n' echo $#
ok 0 'one\n' cat "$spool/$1"
ok 0 'one\nin\ntwo\none\nin\ntwo\n' cat "$spool/$2"
ok 0 'my title\n\fone\n' sh -c "sed 1,2d '$spool/$3'"
ok 0 'two\n' cat "$spool/$4"
ok 0 'one\n' cat "$spool/$5"
for f do rm "$spool/$f"; done
