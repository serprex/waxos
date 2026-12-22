# for expand & unexpand. Needs opt.awk
# tab stops from a -t list: one number for every so many columns, or columns by commas or blanks
function tablist(l,   n, i, t) {
	n = split(l, t, /[, ]+/)
	if (n == 0) usage("bad tab list")
	for (i = 1; i <= n; i++) {
		if (t[i] !~ /^[0-9]+$/ || t[i] + 0 < 1 || (i > 1 && t[i] + 0 <= stop[i - 1])) usage("bad tab list: " l)
		stop[i] = t[i] + 0
	}
	nstops = n
}
# the column after a tab at col, or -1 past the last stop
function nexttab(col,   i) {
	if (nstops == 1) return col + stop[1] - col % stop[1]
	for (i = 1; i <= nstops; i++) if (stop[i] > col) return stop[i]
	return -1
}
