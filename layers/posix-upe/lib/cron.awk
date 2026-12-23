# Runs the commands of a crontab. crontab starts it, see user/crontab. Vars:
#   tab     the crontab. This ends once it's gone
#   check   a crontab: says what's wrong with it, & exits 1 if something is
#   list    with tab, only writes what it would run at this time, given as minute hour day month weekday
@include "tmpdir.awk"

BEGIN {
	split("0 0 1 1 0", LOW, " ")
	split("59 23 31 12 6", HIGH, " ")
	if (check != "") exit !readtab(check)
	if (list != "") {
		split(list, now, " ")
		readtab(tab)
		for (i = 1; i <= n; i++) if (due(i)) print CMD[i]
		exit
	}
	srand()
	was = int(srand() / 60)
	while (1) {
		srand()
		t = srand()
		system("sleep " (60 - t % 60))
		srand()
		t = int(srand() / 60)
		if (system("[ -f " q(tab) " ]")) exit
		# when the clock was set, or waxos was stopped for long, those between aren't run
		if (t < was || t - was > 60) was = t - 1
		if (t == was) continue
		readtab(tab)
		while (was < t) {
			clock(++was)
			for (i = 1; i <= n; i++) if (due(i)) start(CMD[i])
		}
	}
}
function q(s) { gsub(/'/, "'\\''", s); return "'" s "'" }

# the lines of f: their times in T[i,1..5] & commands in CMD, n of them. 0 when one is wrong
function readtab(f,   l, k, i, ok) {
	n = k = 0
	ok = 1
	while ((getline l < f) > 0) {
		k++
		if (l ~ /^[ \t]*(#|$)/) continue
		n++
		for (i = 1; i <= 5; i++) {
			sub(/^[ \t]+/, "", l)
			match(l, /^[^ \t]*/)
			T[n, i] = substr(l, 1, RLENGTH)
			l = substr(l, RLENGTH + 1)
			if (!valid(T[n, i], LOW[i] + 0, HIGH[i] + 0)) {
				print "crontab: line " k ": bad " (i == 1 ? "minute" : i == 2 ? "hour" : i == 3 ? "day" : i == 4 ? "month" : "weekday") " " T[n, i] > "/dev/stderr"
				n--
				ok = 0
				break
			}
		}
		if (i <= 5) continue
		sub(/^[ \t]+/, "", l)
		if (l == "") { print "crontab: line " k ": no command" > "/dev/stderr"; n--; ok = 0; continue }
		CMD[n] = l
	}
	close(f)
	return ok
}
function valid(s, low, high,   a, m, i, r) {
	if (s == "*") return 1
	if (s !~ /^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$/) return 0
	m = split(s, a, ",")
	for (i = 1; i <= m; i++) {
		if (split(a[i], r, "-") == 1) r[2] = r[1]
		if (r[1] + 0 < low || r[2] + 0 > high || r[1] + 0 > r[2] + 0) return 0
	}
	return 1
}
# whether v is in s
function has(s, v,   a, m, i, r) {
	if (s == "*") return 1
	m = split(s, a, ",")
	for (i = 1; i <= m; i++) {
		if (split(a[i], r, "-") == 1) r[2] = r[1]
		if (v + 0 >= r[1] + 0 && v + 0 <= r[2] + 0) return 1
	}
	return 0
}
# whether command i is to run at now: minute, hour, day, month & weekday
function due(i,   date) {
	if (!has(T[i, 1], now[1]) || !has(T[i, 2], now[2])) return 0
	date = has(T[i, 3], now[3]) && has(T[i, 4], now[4])
	if (T[i, 5] == "*") return date
	if (T[i, 3] == "*" && T[i, 4] == "*") return has(T[i, 5], now[5])
	return date || has(T[i, 5], now[5])
}
# sets now to minute m since 1970
function clock(m,   d, y, len, k) {
	now[1] = m % 60
	now[2] = int(m / 60) % 24
	d = int(m / 1440)
	now[5] = (d + 4) % 7
	for (y = 1970; d >= (len = leap(y) ? 366 : 365); y++) d -= len
	for (k = 1; d >= (len = k == 2 ? 28 + leap(y) : 30 + (k + (k > 7)) % 2); k++) d -= len
	now[3] = d + 1
	now[4] = k
}
function leap(y) { return y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) }

# runs command c, & mails what it writes
function start(c,   i, s, in_, first, dir, out, env) {
	# the first % that isn't \% starts its stdin
	first = c
	in_ = ""
	for (i = 1; i <= length(c); i++) {
		s = substr(c, i, 1)
		if (s == "\\") i++
		else if (s == "%") { first = substr(c, 1, i - 1); in_ = substr(c, i + 1) "%"; break }
	}
	gsub(/\\%/, "%", first)
	s = ""
	for (i = 1; i <= length(in_); i++) {
		if (substr(in_, i, 2) == "\\%") { s = s "%"; i++ }
		else s = s (substr(in_, i, 1) == "%" ? "\n" : substr(in_, i, 1))
	}
	# with nowhere to keep what it writes, it still runs
	dir = tmpdir("cron")
	out = dir != "" ? dir "/out" : "/dev/null"
	env = "env -i HOME=" q(ENVIRON["HOME"] != "" ? ENVIRON["HOME"] : "/") " LOGNAME=root PATH=/bin SHELL=/bin/sh"
	# mailx looks at these
	split("MAIL TMPDIR WAXBIN WAXLIB", W, " ")
	for (i = 1; i <= 4; i++) if (ENVIRON[W[i]] != "") env = env " " W[i] "=" q(ENVIRON[W[i]])
	system("{ cd; printf %s " q(s) " | " env " sh -c " q(first) " >" q(out) " 2>&1; [ ! -s " q(out) " ] || " \
		env " MAILRC=/dev/null mailx -n -s " q("cron: " first) " root <" q(out) (dir != "" ? "; rm -rf " q(dir) : "") "; } &")
}
