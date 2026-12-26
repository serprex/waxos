filt="sed 's,[0-9][0-9]*$,N,'"
ok 0 '/dev/pts/N\n' pty tty
filt=
ok 0 '24 80\n' pty stty size
ok 0 '7 200\n' pty -s 7x200 stty size
bad 2 '' pty
bad 2 '' pty -s 7 tty
bad 2 '' pty -s 0x5 tty
bad 2 '' pty -s 5x70000 tty
bad 127 '' pty nosuch
ok 5 '' pty sh -c 'exit 5'
# stderr is that terminal too, & stdin's end isn't typed
ok 0 'a\nb\n' pty sh -c 'echo a; echo b >&2' </dev/null
echo hey | ok 0 'hey\ngot hey\n' pty sh -c 'read -r a; echo "got $a"'
# a file larger than what can wait goes through both ways
awk 'BEGIN { for (i = 0; i < 9000; i++) print "line " i; printf "\004" }' >k.txt
ok 0 '9000\n' sh -c 'pty sh -c "stty -echo; echo; wc -l" <k.txt | tail -n 1 | tr -d " "'
# job control: ^Z stops only what's in front there
typed() { sleep .3; printf 'cat\n'; sleep .3; printf '\032'; sleep .3; printf 'fg\n'; sleep .3; printf 'more\n'; sleep .2; printf '\004'; sleep .2; printf 'echo =$?; exit 3\n'; }
typed | pty sh -i >j.out
ok 3 '' sh -c 'printf "exit 3\\n" | pty sh -i >/dev/null'
ok 0 '1\n' sh -c 'grep -c "Stopped.*cat" j.out'
ok 0 'more\nmore\n' grep '^more' j.out
ok 0 '=0\n' grep '^=' j.out
# ^C ends it, & not what's outside
{ sleep .3; printf '\003'; } | ok 130 '^C' pty sleep 9
# messages are for each terminal
ok 0 'is y\nis n\nis y\n' pty sh -c 'mesg; mesg n; mesg; mesg y; mesg'
# one in another isn't the same
ok 0 'other\n' pty sh -c '[ "$(tty)" = "$(pty tty)" ] || echo other'
