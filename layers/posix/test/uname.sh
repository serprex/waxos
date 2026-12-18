ok 0 'waxos\n' uname
ok 0 'x86_64\n' uname -m
ok 0 'waxos 0.1\n' uname -sr
ok 0 'waxos waxos 0.1 1 x86_64\n' uname -a
bad 2 '' uname -q
