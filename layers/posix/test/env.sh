ok 0 'A=1\nB=2\n' env -i A=1 B=2
ok 0 'A=3\n' env -i A=1 A=3
ok 0 'hi\n' env echo hi
ok 0 'x\n' env -- echo x
ok 1 '' env false
bad 127 '' env nosuchcmd
ok 0 'hi\n' env A=1 echo hi
ok 0 'A=1\nB=2\n' env -i A=1 B=2 env
ok 0 'A=3\nB=2\n' env -i A=1 B=2 env A=3 B=2 env
ok 0 '1 x=y\n' env A=1 'B=x=y' sh -c 'echo $A $B'
export ENV_T=old
ok 0 'new\n' env ENV_T=new sh -c 'echo $ENV_T'
ok 0 'old\n' env A=1 sh -c 'echo $ENV_T'
ok 0 'unset\n' env -i sh -c 'echo ${ENV_T-unset}'
unset ENV_T
bad 127 '' env -i A=1 nosuchcmd
