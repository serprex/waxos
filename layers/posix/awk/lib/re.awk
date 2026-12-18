# BREs & EREs for awk scripts. awk's regexes are EREs, so bre(s) & ere(s) turn POSIX regex text into
# awk regex text. A BRE back-reference (\1 in the regex itself) can't be done: reerr says so.
# rematch(s, re) is match() that also finds where the groups matched: G0[i] & GL[i] are the start
# & length of group i, GL[i] is -1 when the group took no part.

# where the bracket expression starting at s's char i ends
function rebrend(s, i,   n, c) {
	n = length(s); i++
	if (substr(s, i, 1) == "^") i++
	if (substr(s, i, 1) == "]") i++
	for (; i <= n; i++) {
		c = substr(s, i, 2)
		if (c == "[:" || c == "[=" || c == "[.") {
			c = index(substr(s, i + 2), substr(c, 2, 1) "]")
			if (c) i += c + 2
		} else if (substr(c, 1, 1) == "]") return i
	}
	reerr = "no ] for ["
	return n
}

# a bracket expression for awk: in awk \ escapes inside [], in POSIX it doesn't
function rebr(b) { gsub(/\\/, "\\\\", b); return b }

function bre(s,   o, i, n, c, d, j, first) {
	o = ""; n = length(s); first = 1; reerr = ""
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (c == "\\") {
			d = substr(s, ++i, 1)
			if (d == "(") { o = o "("; first = 1; continue }
			if (d == ")") o = o ")"
			else if (d == "{") {
				j = index(substr(s, i), "\\}")
				if (!j) { reerr = "no \\} for \\{"; return o }
				o = o "{" substr(s, i + 1, j - 2) "}"; i += j
			} else if (d ~ /[1-9]/) { reerr = "back-references (\\" d ") aren't supported"; o = o d }
			else if (d == "n") o = o "\n"
			else if (d == "") o = o "\\\\"
			else if (d ~ /[][.*^$\\\/]/) o = o "\\" d
			else o = o reesc(d)
		} else if (c == "[") { j = rebrend(s, i); o = o rebr(substr(s, i, j - i + 1)); i = j }
		else if (c == "*" && first) o = o "\\*"
		else if (c == "^") { o = o (first ? "^" : "\\^"); continue }
		else if (c == "$") o = o (i == n || substr(s, i + 1, 2) == "\\)" ? "$" : "\\$")
		else o = o (c ~ /[.*]/ ? c : reesc(c))
		first = 0
	}
	return o
}

function ere(s,   o, i, n, c, j) {
	o = ""; n = length(s); reerr = ""
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (c == "\\") { o = o substr(s, i, 2); i++ }
		else if (c == "[") { j = rebrend(s, i); o = o rebr(substr(s, i, j - i + 1)); i = j }
		else if (c == "*" && (i == 1 || substr(s, i - 1, 1) ~ /[(|^]/)) o = o "\\*"
		else o = o c
	}
	return o
}

# c as a regex matching itself
function reesc(c) { return c ~ /[][(){}.*+?^$|\\\/]/ ? "\\" c : c }

# a fixed string as a regex
function refix(s,   o, i) {
	o = ""
	for (i = 1; i <= length(s); i++) o = o reesc(substr(s, i, 1))
	return o
}

# re matching either case, for text that has been put in lower case
function reicase(re) {
	re = tolower(re)
	gsub(/\[:(upper|lower):\]/, "[:alpha:]", re)
	return re
}

# where the atom of awk regex re starting at char i ends
function reatom(re, i,   c, d) {
	c = substr(re, i, 1)
	if (c == "\\") return i + 1
	if (c == "[") return rebrend(re, i)
	if (c != "(") return i
	for (d = 0; i <= length(re); i++) {
		c = substr(re, i, 1)
		if (c == "\\") i++
		else if (c == "[") i = rebrend(re, i)
		else if (c == "(") d++
		else if (c == ")" && !--d) return i
	}
	return i
}

# how many groups re has
function rengr(re,   i, n, c) {
	for (i = 1; i <= length(re); i++) {
		c = substr(re, i, 1)
		if (c == "\\") i++
		else if (c == "[") i = rebrend(re, i)
		else if (c == "(") n++
	}
	return n + 0
}

# re split at its top level |: the parts go in A, gives how many
function realts(re, A,   i, n, c, from) {
	n = 0; from = 1
	for (i = 1; i <= length(re); i++) {
		c = substr(re, i, 1)
		if (c == "|") { A[++n] = substr(re, from, i - from); from = i + 1 }
		else i = reatom(re, i)
	}
	A[++n] = substr(re, from)
	return n
}

# re, with no top level |, split into atoms: P[i] the atom, Q[i] what repeats it. Gives how many
function repieces(re, P, Q,   i, j, n, c) {
	n = 0
	for (i = 1; i <= length(re); i = j + 1) {
		j = reatom(re, i)
		P[++n] = substr(re, i, j - i + 1); Q[n] = ""
		while (1) {
			c = substr(re, j + 1, 1)
			if (c ~ /[*+?]/) { Q[n] = Q[n] c; j++ }
			else if (c == "{" && substr(re, j + 2, 1) ~ /[0-9]/) {
				c = index(substr(re, j + 1), "}")
				Q[n] = Q[n] substr(re, j + 1, c); j += c
			} else break
		}
	}
	return n
}

# does all of s match re
function reall(s, re) { return re == "" ? s == "" : s ~ ("^(" re ")$") }

# re matches all of s, which starts at char at of the text: set G0 & GL for re's groups,
# which are numbered from g+1. Each part takes the most it can, leftmost first, as POSIX says
function recap(re, s, at, g,   A, na, a, i, j, k, n, P, Q, rest, x, in_) {
	na = realts(re, A)
	for (a = 1; a < na; a++) {
		if (reall(s, A[a])) break
		g += rengr(A[a])
	}
	n = repieces(A[a], P, Q)
	for (i = 1; i <= n; i++) {
		if (!rengr(P[i])) {
			rest = ""
			for (j = i + 1; j <= n; j++) rest = rest P[j] Q[j]
			if (!rengr(rest)) return
		}
		rest = ""
		for (j = i + 1; j <= n; j++) rest = rest P[j] Q[j]
		x = P[i] Q[i]
		for (k = length(s); k > 0; k--)
			if (reall(substr(s, 1, k), x) && reall(substr(s, k + 1), rest)) break
		if (substr(P[i], 1, 1) == "(") {
			in_ = substr(P[i], 2, length(P[i]) - 2)
			if (Q[i] == "") { G0[g + 1] = at; GL[g + 1] = k; recap(in_, substr(s, 1, k), at, g + 1) }
			else if (k > 0) {
				# a repeated group is where it matched the last time
				for (j = 0; j < k; j++)
					if (reall(substr(s, j + 1, k - j), in_) && reall(substr(s, 1, j), "(" in_ ")*")) break
				G0[g + 1] = at + j; GL[g + 1] = k - j
				recap(in_, substr(s, j + 1, k - j), at + j, g + 1)
			}
		}
		g += rengr(P[i]); s = substr(s, k + 1); at += k
	}
}

function rematch(s, re,   i) {
	for (i = 1; i <= 9; i++) { G0[i] = 0; GL[i] = -1 }
	if (!match(s, re)) return 0
	i = RSTART
	recap(re, substr(s, RSTART, RLENGTH), RSTART, 0)
	RSTART = i
	return i
}
