# Time zones & strftime, for date & at. Needs date.awk
# days since 1970-01-01 of a date
function days(y, m, d,   era, yoe, doy) {
	if (m <= 2) y--
	era = int((y >= 0 ? y : y - 399) / 400); yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468
}
# $TZ is taken apart from the start of TZS; each of these takes its part off & sets TZBAD when it's wrong
function tzname(   n) {
	if (match(TZS, /^<[-+A-Za-z0-9]+>/)) n = substr(TZS, 2, RLENGTH - 2)
	else if (match(TZS, /^[A-Za-z][A-Za-z][A-Za-z]+/)) n = substr(TZS, 1, RLENGTH)
	else { TZBAD = 1; return "" }
	TZS = substr(TZS, RLENGTH + 1)
	return n
}
# [+-]hh[:mm[:ss]] as seconds
function tztime(   s, P) {
	if (!match(TZS, /^[-+]?[0-9]+(:[0-9]+(:[0-9]+)?)?/)) { TZBAD = 1; return 0 }
	s = substr(TZS, 1, RLENGTH); TZS = substr(TZS, RLENGTH + 1)
	split(s, P, ":"); sub(/^[-+]/, "", P[1])
	return (s ~ /^-/ ? -1 : 1) * (P[1] * 3600 + P[2] * 60 + P[3])
}
# ,date[/time]: rule i is its kind RK (J, n or M), its numbers RA RB RC & its time RWHEN
function tzrule(i,   s, P) {
	RWHEN[i] = 7200
	if (match(TZS, /^,M[0-9]+\.[0-9]+\.[0-9]+/)) {
		RK[i] = "M"; split(substr(TZS, 3, RLENGTH - 2), P, "."); RA[i] = P[1] + 0; RB[i] = P[2] + 0; RC[i] = P[3] + 0
		if (RA[i] < 1 || RA[i] > 12 || RB[i] < 1 || RB[i] > 5 || RC[i] > 6) TZBAD = 1
	} else if (match(TZS, /^,J?[0-9]+/)) {
		s = substr(TZS, 2, RLENGTH - 1); RK[i] = s ~ /^J/ ? "J" : "n"; sub(/^J/, "", s); RA[i] = s + 0
	} else { TZBAD = 1; return }
	TZS = substr(TZS, RLENGTH + 1)
	if (TZS ~ /^\//) { TZS = substr(TZS, 2); RWHEN[i] = tztime() }
}
# when rule i is in year y, in seconds, by the clock that's in use before it
function ruletime(i, y,   d, n) {
	if (RK[i] == "n") d = days(y, 1, 1) + RA[i]
	# J doesn't count February 29
	else if (RK[i] == "J") d = days(y, 1, 1) + RA[i] - 1 + (leap(y) && RA[i] >= 60)
	else {
		d = days(y, RA[i], 1)
		# 1970-01-01 was a Thursday
		d += (RC[i] - (d + 4) % 7 + 7) % 7 + (RB[i] - 1) * 7
		n = RA[i] == 12 ? days(y + 1, 1, 1) : days(y, RA[i] + 1, 1)
		while (d >= n) d -= 7
	}
	return d * 86400 + RWHEN[i]
}
# sets ZONE & ZOFF, the zone's name & how far it's ahead of UTC, for time t
function setzone(t,   std, so, dst, d0, from, to, on) {
	ZONE = "UTC"; ZOFF = 0; TZBAD = 0
	TZS = ENVIRON["TZ"]
	if (TZS == "") return
	std = tzname(); so = -tztime()
	if (!TZBAD && TZS != "") {
		dst = tzname()
		d0 = TZS ~ /^[-+0-9]/ ? -tztime() : so + 3600
		# no rule: the one the US has
		if (TZS == "") TZS = ",M3.2.0,M11.1.0"
		tzrule(1); tzrule(2)
		if (TZS != "") TZBAD = 1
	}
	if (TZBAD) return
	ZONE = std; ZOFF = so
	if (dst == "") return
	civil(floor((t + so) / 86400))
	from = ruletime(1, Y) - so; to = ruletime(2, Y) - d0
	on = from < to ? t >= from && t < to : t >= from || t < to
	if (on) { ZONE = dst; ZOFF = d0 }
}
function floor(x,   i) { i = int(x); return i > x ? i - 1 : i }
# t formatted as strftime does, in the zone setzone found
function strftime_(f, t,   day, secs, out, i, c, H, Mi, S, yday, wday, m, wk, iy, mons, wdays, ld) {
	split("January February March April May June July August September October November December", mons, " ")
	split("Sunday Monday Tuesday Wednesday Thursday Friday Saturday", wdays, " ")
	day = floor((t + ZOFF) / 86400); secs = t + ZOFF - day * 86400
	civil(day)
	H = int(secs / 3600); Mi = int(secs % 3600 / 60); S = secs % 60
	wday = (day % 7 + 11) % 7
	yday = D - 1
	split("31 28 31 30 31 30 31 31 30 31 30 31", ld, " ")
	ld[2] += leap(Y)
	for (m = 1; m < M; m++) yday += ld[m]
	out = ""
	for (i = 1; i <= length(f); i++) {
		c = substr(f, i, 1)
		if (c != "%" || i == length(f)) { out = out c; continue }
		c = substr(f, ++i, 1)
		if (c == "E" || c == "O") c = substr(f, ++i, 1)
		if (c == "a") out = out substr(wdays[wday + 1], 1, 3)
		else if (c == "A") out = out wdays[wday + 1]
		else if (c == "b" || c == "h") out = out substr(mons[M], 1, 3)
		else if (c == "B") out = out mons[M]
		else if (c == "c") out = out strftime_("%a %b %e %H:%M:%S %Y", t)
		else if (c == "C") out = out sprintf("%02d", int(Y / 100))
		else if (c == "d") out = out sprintf("%02d", D)
		else if (c == "D" || c == "x") out = out sprintf("%02d/%02d/%02d", M, D, Y % 100)
		else if (c == "e") out = out sprintf("%2d", D)
		else if (c == "F") out = out sprintf("%04d-%02d-%02d", Y, M, D)
		else if (c == "H") out = out sprintf("%02d", H)
		else if (c == "I") out = out sprintf("%02d", (H + 11) % 12 + 1)
		else if (c == "j") out = out sprintf("%03d", yday + 1)
		else if (c == "m") out = out sprintf("%02d", M)
		else if (c == "M") out = out sprintf("%02d", Mi)
		else if (c == "n") out = out "\n"
		else if (c == "p") out = out (H < 12 ? "AM" : "PM")
		else if (c == "r") out = out strftime_("%I:%M:%S %p", t)
		else if (c == "R") out = out sprintf("%02d:%02d", H, Mi)
		else if (c == "s") out = out sprintf("%d", t)
		else if (c == "S") out = out sprintf("%02d", S)
		else if (c == "t") out = out "\t"
		else if (c == "T" || c == "X") out = out sprintf("%02d:%02d:%02d", H, Mi, S)
		else if (c == "u") out = out (wday ? wday : 7)
		else if (c == "U") out = out sprintf("%02d", int((yday + 7 - wday) / 7))
		else if (c == "W") out = out sprintf("%02d", int((yday + 7 - (wday + 6) % 7) / 7))
		else if (c == "V" || c == "G" || c == "g") {
			# ISO 8601: weeks start on Monday, week 1 has the year's first Thursday
			wk = int((yday - (wday + 6) % 7 + 10) / 7); iy = Y
			if (wk < 1) { iy--; wk = int((yday + 365 + leap(iy) - (wday + 6) % 7 + 10) / 7) }
			else if (wk == 53 && yday - (wday + 6) % 7 + 3 >= 365 + leap(Y)) { wk = 1; iy++ }
			out = out (c == "V" ? sprintf("%02d", wk) : c == "G" ? iy : sprintf("%02d", iy % 100))
		}
		else if (c == "w") out = out wday
		else if (c == "y") out = out sprintf("%02d", Y % 100)
		else if (c == "Y") out = out Y
		else if (c == "z") out = out sprintf("%s%02d%02d", ZOFF < 0 ? "-" : "+", int((ZOFF < 0 ? -ZOFF : ZOFF) / 3600), int((ZOFF < 0 ? -ZOFF : ZOFF) % 3600 / 60))
		else if (c == "Z") out = out ZONE
		else if (c == "%") out = out "%"
		else out = out "%" c
	}
	return out
}
