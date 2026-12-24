# The time an at-job is for. at runs this. Vars:
#   spec    a timespec: time [date] [increment], or now [increment]
#   arg     or what -t was given: [[CC]YY]MMDDhhmm[.SS]
#   show    or a time in seconds since 1970, to write as at does
# Writes the time in seconds, or says what's wrong & exits with 1. $DATE_NOW stands in for the time now, as in date
@include "date.awk"
@include "zone.awk"
function die(m) { print "at: " m > "/dev/stderr"; exit 1 }
function bad() { die("bad time: " (arg != "" ? arg : spec)) }
# seconds since 1970 of a time in the zone. Days & seconds can be past the end of theirs, & months too
function utc(y, m, d, s,   t, i) {
	y += floor((m - 1) / 12)
	m = (m - 1) % 12
	if (m < 0) m += 12
	s += days(y, m + 1, d) * 86400
	t = s
	# the offset is that of the time itself
	for (i = 0; i < 2; i++) { setzone(t); t = s - ZOFF }
	return t
}
# sets Y M D & SEC, of the day, to those of time t in the zone
function here(t) {
	setzone(t)
	civil(floor((t + ZOFF) / 86400))
	SEC = t + ZOFF - floor((t + ZOFF) / 86400) * 86400
}
function monthdays(y, m) { return m == 2 ? 28 + leap(y) : 30 + (m + (m > 7)) % 2 }
# the next token: a number, a word or a sign. "" at the end
function next_() {
	sub(/^[ \t\n]+/, "", spec_)
	match(spec_, /^([0-9]+|[a-z]+|.)/)
	tok = substr(spec_, 1, RLENGTH)
	spec_ = substr(spec_, RLENGTH + 1)
	if (RLENGTH < 0) tok = ""
}
# which of the words in list tok is, whole or its first three letters, or 0
function which(list,   a, n, i) {
	n = split(list, a, " ")
	for (i = 1; i <= n; i++) if (tok == a[i] || tok == substr(a[i], 1, 3)) return i
	return 0
}
function clock(   h, m, four) {
	if (tok == "noon") { next_(); return 43200 }
	if (tok == "midnight") { next_(); return 0 }
	if (tok !~ /^([0-9][0-9]?|[0-9][0-9][0-9][0-9])$/) bad()
	four = length(tok) == 4
	h = four ? int(tok / 100) : tok + 0
	m = four ? tok % 100 : 0
	next_()
	if (tok == ":" && !four) {
		next_()
		if (tok !~ /^[0-9][0-9]?$/) bad()
		m = tok + 0
		next_()
	}
	if (tok == "am" || tok == "pm") {
		if (h < 1 || h > 12) bad()
		h = h % 12 + (tok == "pm") * 12
		next_()
	}
	if (h > 23 || m > 59) bad()
	if (tok == "utc" || tok == "gmt" || tok == "z") { ENVIRON["TZ"] = "UTC"; next_() }
	return h * 3600 + m * 60
}
function parse(   y, m, d, s, k, n, given, day) {
	spec_ = tolower(spec)
	next_()
	if (tok == "now") {
		next_()
		here(t0)
		y = Y; m = M; d = D; s = SEC
		given = 1
	} else {
		s = clock()
		here(t0)
		y = Y; m = M; d = D
		if (k = which("january february march april may june july august september october november december")) {
			next_()
			if (tok !~ /^[0-9][0-9]?$/) bad()
			n = tok + 0
			next_()
			m = k
			d = n
			if (tok == ",") {
				next_()
				if (tok !~ /^[0-9][0-9][0-9][0-9]$/) bad()
				y = tok + 0
				next_()
			# this month's past days are past, but another month is next year's
			} else if (k != M && utc(y, m, d, s) < t0) y++
			if (d < 1 || d > monthdays(y, m)) bad()
			given = 1
		} else if (k = which("sunday monday tuesday wednesday thursday friday saturday")) {
			next_()
			day = days(y, m, d)
			n = (k - 1 - (day + 4) % 7 + 7) % 7
			if (!n && s < SEC) n = 7
			d += n
			given = 1
		} else if (tok == "today") { next_(); given = 1 }
		else if (tok == "tomorrow") { next_(); d++; given = 1 }
		if (!given && s < SEC) d++
	}
	if (tok == "+" || tok == "next") {
		n = 1
		if (tok == "+") {
			next_()
			if (tok !~ /^[0-9]+$/) bad()
			n = tok + 0
		}
		next_()
		sub(/s$/, "", tok)
		if (tok == "day") d += n
		else if (tok == "week") d += 7 * n
		else if (tok == "month") m += n
		else if (tok == "year") y += n
		else if (tok == "minute") k = n * 60
		else if (tok == "hour") k = n * 3600
		else bad()
		if (tok != "minute" && tok != "hour") k = 0
		next_()
	} else k = 0
	if (tok != "") bad()
	return utc(y, m, d, s) + k
}
# as touch -t has it
function touched(   s, n, y) {
	if (arg !~ /^[0-9]+(\.[0-9][0-9])?$/) bad()
	s = arg
	n = sub(/\..*/, "", s) ? substr(arg, length(arg) - 1) : 0
	here(t0)
	if (length(s) == 8) y = Y
	else if (length(s) == 10) { y = substr(s, 1, 2); y += y < 69 ? 2000 : 1900; s = substr(s, 3) }
	else if (length(s) == 12) { y = substr(s, 1, 4) + 0; s = substr(s, 5) }
	else bad()
	split(substr(s, 1, 2) " " substr(s, 3, 2) " " substr(s, 5, 2) " " substr(s, 7, 2), F, " ")
	if (F[1] < 1 || F[1] > 12 || F[2] < 1 || F[2] > monthdays(y, F[1] + 0) || F[3] > 23 || F[4] > 59 || n > 60) bad()
	return utc(y, F[1] + 0, F[2] + 0, F[3] * 3600 + F[4] * 60 + n)
}
BEGIN {
	t0 = ENVIRON["DATE_NOW"] != "" ? ENVIRON["DATE_NOW"] + 0 : now()
	if (show != "") { setzone(show + 0); print strftime_("%a %b %e %T %Y", show + 0); exit }
	t = arg != "" ? touched() : parse()
	if (t < t0) die("that time is past: " (arg != "" ? arg : spec))
	printf "%d\n", t
}
