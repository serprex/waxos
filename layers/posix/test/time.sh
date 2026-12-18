bad 0 'a b\n' time echo a b
bad 0 'a b\n' time -p echo a b
bad 0 '%%s\n' time -- echo %s
printf 'in\n' | bad 0 'in\n' time cat
bad 1 '' time false
bad 7 '' time sh -c 'exit 7'
bad 127 '' time nosuchcmd
bad 2 '' time
bad 2 '' time -x true
# the report: 3 lines on stderr, with the digits made 0
ok 0 'real 0.0\nuser 0.0\nsys 0.0\n' sh -c "time -p true 2>&1 | sed 's/[0-9][0-9]*/0/g'"
# a sleep takes real time but little CPU time, a loop takes CPU time, also when a command's command runs it
ok 0 '1 1\n' sh -c "time sleep 0.5 2>&1 | awk '{ t[\$1] = \$2 } END { print t[\"real\"] >= 0.5, t[\"user\"] + t[\"sys\"] < 0.4 }'"
ok 0 '1 1\n' sh -c "time sh -c 'awk \"BEGIN { while (i < 3000000) i++ }\"' 2>&1 | awk '{ t[\$1] = \$2 } END { print (t[\"user\"] > 0.01), t[\"user\"] + t[\"sys\"] <= t[\"real\"] + 0.05 }'"
