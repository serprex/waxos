# Starts what runs the jobs at & crontab have from before waxos was stopped, then the command it's given. /etc/waxos/init has it
#   sh boot.sh utility [arg ..]
for f in /var/spool/at/[a-zA-Z].*; do
	[ ! -f "$f" ] || /lib/session sh /lib/atrun.sh /var/spool/at </dev/null >/dev/null 2>&1 &
	break
done
if [ -s /var/spool/cron/root ] && [ -f /lib/cron.awk ]; then
	ps -A -o args | grep -q '^awk.*cron\.awk$' || /lib/session awk -v tab=/var/spool/cron/root -f /lib/cron.awk </dev/null >/dev/null 2>&1 &
fi
exec "$@"
