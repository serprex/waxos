# the time as date has it
filt="sed 's/[A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]/TIME/; s/ [0-9]*\$/ PID/'"
ok 0 'root tty TIME\n' who
ok 0 'root tty TIME\n' who -s
ok 0 'root tty TIME ? PID\n' who -u
ok 0 'NAME LINE TIME\nroot tty TIME\n' who -H
ok 0 'reboot system boot TIME\n' who -b
ok 0 '' who -r
ok 0 'root # users=1\n' sh -c 'echo $(who -q)'
filt="sed 's/[A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]\$/TIME/; s/ [-+?] / S /'"
ok 0 'root S tty TIME\n' who -T
filt=
bad 1 '' who nofile
bad 2 '' who a b c
bad 2 '' who -Z
