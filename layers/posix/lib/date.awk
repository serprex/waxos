# for date & cal
# the time now, in seconds since 1970 UTC: srand() keeps the time as its seed
function now(   t) { srand(); t = srand(); srand(t); return t }
# sets Y, M & D to the date that is days after 1970-01-01
function civil(days,   z, era, doe, yoe, doy, mp) {
	z = days + 719468
	era = int((z >= 0 ? z : z - 146096) / 146097)
	doe = z - era * 146097
	yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
	Y = yoe + era * 400
	doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
	mp = int((5 * doy + 2) / 153)
	D = doy - int((153 * mp + 2) / 5) + 1
	M = mp < 10 ? mp + 3 : mp - 9
	if (M <= 2) Y++
}
function leap(y) { return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 }
