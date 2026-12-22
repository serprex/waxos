filt='sed "1s/as of ... ... .. ..:..:.. .* ....$/as of DATE/"'
ok 0 'IPC status from waxos as of DATE\nMessage Queue facility not in system.\nShared Memory facility not in system.\nSemaphore facility not in system.\n' ipcs
ok 0 'IPC status from waxos as of DATE\nMessage Queue facility not in system.\nSemaphore facility not in system.\n' ipcs -sqa
ok 0 'IPC status from waxos as of DATE\nShared Memory facility not in system.\n' ipcs -m -bcopt
filt=
bad 2 '' ipcs -z
bad 2 '' ipcs x
ok 0 '' ipcrm
bad 1 '' ipcrm -q 0
bad 1 '' ipcrm -M 0x12 -s 3
bad 2 '' ipcrm -q
bad 2 '' ipcrm x
