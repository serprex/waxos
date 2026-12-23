# there may be a crontab already, so these only test what doesn't put one there. cron.awk says what it would run
export MAIL="$PWD/m"
printf '# nothing\n\n0-59 24 * * * x\n' | bad 1 '' crontab
printf '* * * * *\n' | bad 1 '' crontab
printf '5-1 * * * * x\n' | bad 1 '' crontab
printf '* * 0 * * x\n' | bad 1 '' crontab
bad 1 '' crontab nosuchfile
bad 2 '' crontab -l -r
bad 2 '' crontab -z
printf '# a line for each day\n0 0 1,15 * 1 both\n0 0 * * 1 monday\n15 3 * * 1-5 week\n* * * 2 * feb\n\t30   12-14  5 2  *   echo  a%%b\n' >tab
at() { ok 0 "$2" sh -c 'awk -v tab=tab -v list="$1" -f "${WAXLIB:-/lib}/cron.awk"' sh "$1"; }
at '0 0 1 1 3' 'both\n'
at '0 0 7 1 1' 'both\nmonday\n'
at '0 0 7 1 2' ''
at '15 3 7 1 5' 'week\n'
at '15 3 7 1 6' ''
at '30 13 5 2 0' 'feb\necho  a%%b\n'
at '30 13 5 3 0' ''
# its files are in a new dir in TMPDIR, whatever is there already, & are gone after
mkdir "c't d" "c't d/crontab.0"
echo old >"c't d/crontab.0/crontab"
printf '* * * * *\n' | bad 1 '' env TMPDIR="c't d" crontab
ok 0 'crontab.0\nold\n' sh -c "ls \"c't d\"; cat \"c't d/crontab.0/crontab\""
printf '* * * * * x\n' | bad 1 '' env TMPDIR=nosuchdir crontab
