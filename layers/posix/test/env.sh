ok 0 'A=1\nB=2\n' env -i A=1 B=2
ok 0 'A=3\n' env -i A=1 A=3
ok 0 'hi\n' env echo hi
ok 0 'x\n' env -- echo x
ok 1 '' env false
bad 127 '' env nosuchcmd
bad 126 '' env A=1 echo hi
