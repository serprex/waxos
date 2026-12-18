export DATE_NOW=1797550800
ok 0 'Thu Dec 17 23:40:00 UTC 2026\n' date
ok 0 '2026-12-17 351 4 50 50 51\n' date '+%F %j %u %U %W %V'
ok 0 '12/17/26 11:40:00 PM 1797550800\n' date -u '+%D %r %s'
DATE_NOW=951782400 ok 0 '2000-02-29\n' date +%F
bad 1 '' date 01010000
unset DATE_NOW
