# Runs at's jobs when it's time, & ends once there are none. at starts it, with the dir they're in, & sends it USR1 when there's a new one.
# A job is a file QUEUE.TIME.NUMBER there, & while it runs it's in run/. lock is a symlink to our pid: who makes it is the one that runs jobs.
#   sh atrun.sh DIR
lib=$(dirname "$0")
cd "$1" || exit 1
# before there's a lock, as whoever sees that may send one
new=
trap 'new=1' USR1
ln -s $$ lock 2>/dev/null || exit 0

# mails what's in file $2, about job $1
mail() {
	if command -v mailx >/dev/null; then MAILRC=/dev/null mailx -n -s "at job $1" root <"$2"
	else
		box=${MAIL:-${WAXBIN:+$WAXBIN/..}/var/mail/root}
		mkdir -p "$(dirname "$box")"
		{
			echo "From root $(date -u '+%a %b %e %H:%M:%S %Y')"
			printf 'From: root\nTo: root\nSubject: at job %s\n\n' "$1"
			sed 's/^From />&/' "$2"
			echo
		} >>"$box"
	fi
}
# runs job $1, that's in run/ now, & mails what it wrote
job() {
	nice=
	case $1 in b.*) nice="nice -n 10" ;; esac
	$nice "$lib/session" sh "run/$1" </dev/null >"run/$1.out" 2>&1
	st=$?
	if grep -q '^# at -m$' "run/$1"; then
		[ $st = 0 ] && echo "job $1 is done" >"run/$1.mail" || echo "job $1 is done, with status $st" >"run/$1.mail"
	fi
	[ ! -s "run/$1.out" ] || cat "run/$1.out" >>"run/$1.mail"
	[ ! -s "run/$1.mail" ] || mail "$1" "run/$1.mail"
	rm -f "run/$1" "run/$1.out" "run/$1.mail"
}
mkdir -p run
while :; do
	new=
	now=$(date +%s)
	first=
	for f in [a-zA-Z].*; do
		[ -f "$f" ] || continue
		t=${f#*.}
		t=${t%.*}
		if [ "$t" -le "$now" ]; then
			# at -r may have been first
			mv "$f" "run/$f" 2>/dev/null && job "$f" &
		elif [ -z "$first" ] || [ "$t" -lt "$first" ]; then first=$t; fi
	done
	if [ -z "$first" ]; then
		rm -f lock
		# one that came just before that didn't start another
		set -- [a-zA-Z].*
		[ -f "$1" ] && ln -s $$ lock 2>/dev/null || break
		continue
	fi
	n=$((first - now))
	# not for long, as the clock can be set, & USR1 can come right before the wait
	[ $n -le 20 ] || n=20
	if [ -z "$new" ]; then
		sleep $n &
		wait $!
		kill $! 2>/dev/null
	fi
done
wait
