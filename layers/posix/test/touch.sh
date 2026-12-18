ok 0 '' touch touch.a
ok 0 '' test -f touch.a
ok 0 '' touch -c touch.b
ok 1 '' test -e touch.b
filt='awk "{print \$6, \$7, \$8}"'
ok 0 '' touch -t 200001020304.05 touch.a
ok 0 'Jan 2 2000\n' ls -l touch.a
ok 0 '' touch -m -d 2001-02-03T04:05:06Z touch.a
ok 0 'Feb 3 2001\n' ls -l touch.a
ok 0 'Jan 2 2000\n' ls -lu touch.a
ok 0 '' touch -a -t 9912312359 touch.a
ok 0 'Dec 31 1999\n' ls -lu touch.a
ok 0 '' touch -r touch.a touch.c
ok 0 'Feb 3 2001\n' ls -l touch.c
filt=
bad 2 '' touch -t 13011010 touch.a
bad 2 '' touch -d 2001-02-03 touch.a
bad 2 '' touch
