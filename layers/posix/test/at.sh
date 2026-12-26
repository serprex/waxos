# at & batch. First what times mean: it's Friday, 2026-01-30 13:20:30 UTC
t() { ok 0 "$2\n" env DATE_NOW=1769779230 TZ="$3" sh -c 'n=$(awk -v spec="$1" -f "${WAXLIB:-/lib}/attime.awk") && awk -v show=$n -f "${WAXLIB:-/lib}/attime.awk"' sh "$1"; }
t now 'Fri Jan 30 13:20:30 2026'
t '14' 'Fri Jan 30 14:00:00 2026'
t '1320' 'Sat Jan 31 13:20:00 2026'
t '9:05' 'Sat Jan 31 09:05:00 2026'
t '12am' 'Sat Jan 31 00:00:00 2026'
t '12:30 PM tomorrow' 'Sat Jan 31 12:30:00 2026'
t '1130pm' 'Fri Jan 30 23:30:00 2026'
t 'NOON' 'Sat Jan 31 12:00:00 2026'
t 'midnight tomorrow' 'Sat Jan 31 00:00:00 2026'
t '5pm friday' 'Fri Jan 30 17:00:00 2026'
t '5am Fri' 'Fri Feb  6 05:00:00 2026'
t '5am monday' 'Mon Feb  2 05:00:00 2026'
t '8 mar 3' 'Tue Mar  3 08:00:00 2026'
t '8 january 31' 'Sat Jan 31 08:00:00 2026'
t '0800dec25,2027' 'Sat Dec 25 08:00:00 2027'
t 'now + 90 minutes' 'Fri Jan 30 14:50:30 2026'
t 'now next week' 'Fri Feb  6 13:20:30 2026'
t '2pm + 1 week' 'Fri Feb  6 14:00:00 2026'
t '2pm next year' 'Sat Jan 30 14:00:00 2027'
t '2pm tomorrow + 1month' 'Tue Mar  3 14:00:00 2026'
t '2pm+3days' 'Mon Feb  2 14:00:00 2026'
# the zone's, but for utc
t '15' 'Fri Jan 30 15:00:00 2026' CET-1
t '14:10 today + 1 hour' 'Fri Jan 30 15:10:00 2026' CET-1
t '14 utc' 'Fri Jan 30 15:00:00 2026' CET-1
# 9 o'clock stays that when summer time starts
t '9 mar 28 + 1 day' 'Sun Mar 29 09:00:00 2026' CET-1CEST,M3.5.0,M10.5.0/3
for b in '' 25 1360 13pm 0am 5:7:9 '5 feb 30' '5 feb' '5 feb 1 2027' 'now 5pm' 'now + 1' 'now + x days' '5 today x' '9 today' '9 jan 2' 123; do
	bad 1 '' env DATE_NOW=1769779230 awk -v spec="$b" -f "${WAXLIB:-/lib}/attime.awk"
done
u() { ok 0 "$2\n" env DATE_NOW=1769779230 awk -v arg="$1" -f "${WAXLIB:-/lib}/attime.awk"; }
u 01301321 1769779260
u 2601301321 1769779260
u 202601301320.40 1769779240
bad 1 '' env DATE_NOW=1769779230 awk -v arg=01301320 -f "${WAXLIB:-/lib}/attime.awk"
bad 1 '' env DATE_NOW=1769779230 awk -v arg=02300000 -f "${WAXLIB:-/lib}/attime.awk"

# jobs. sh waits till one made its file. mail is ours, whether mailx is there or not
export MAIL="$PWD/mail"
# till file $1 has a line that matches $2, or any
await() { n=0; until grep -q "${2:-.}" "$1" 2>/dev/null || [ $n = 100 ]; do sleep 0.1; n=$((n + 1)); done; }
mkdir "a'b c"
(cd "a'b c" && umask 027 && export V="x'y
z" && echo 'echo "$V" $(umask); pwd >&2; exec 2>&1; echo "$PWD" >$V2; ps -p $$ -o tty= >/dev/null; echo done >"$OLD"/did' | OLD="$PWD/.." V2=/dev/null at now 2>../said)
ok 0 '1\n' grep -c '^job a\.[0-9]*\.[0-9]* at [A-Z][a-z][a-z] [A-Z][a-z][a-z] [ 123][0-9] [0-9:]* 20[0-9][0-9]$' said
await did
# its last line, as the rest is written before
await mail "/a'b c\$"
grep -c "^x'y\$\|^z 0027\$\|/a'b c\$" mail >got
ok 0 '3\n' cat got
# without output there's no mail, but with -m
echo 'echo hi >did2' >job
at -f job now 2>/dev/null; await did2
rm mail did2
at -m -f job now 2>/dev/null; await mail 'is done$'
ok 0 '1\n' grep -c '^job a.* is done$' mail
echo 'ps -p $$ -o nice= >did3' | batch 2>said
await did3
ok 0 '10\n' sh -c 'tr -d " " <did3; grep -q "^job b\." said'
# later ones
j1=$(at -f job 23:59 dec 31, 2099 2>&1 | awk '{ print $2 }')
j2=$(at -q z -f job -t 209901010000 2>&1 | awk '{ print $2 }')
export j1 j2
ok 0 'Thu Dec 31 23:59:00 2099\n' sh -c 'at -l $j1 | cut -f 2'
ok 0 'Thu Jan  1 00:00:00 2099\n' sh -c 'at -l -q z | cut -f 2'
ok 0 'same\n' sh -c '[ "$(at -l | cut -f 1)" = "$j2
$j1" ] && echo same'
bad 1 '' at -l a.1.1
ok 0 '' at -r "$j1" "$j2"
bad 1 '' at -r "$j1"
bad 1 '' at -r ../../x.1.1
ok 0 '' at -l
bad 1 '' at -f job 25:00
bad 1 '' at -f nosuch now
bad 1 '' at -q ab now
bad 2 '' at
bad 2 '' at -t 01010000 now
ok 0 '' at -l
bad 2 '' batch now
