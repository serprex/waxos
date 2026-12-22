# What the SCCS tools share: s-files, SIDs & which deltas make up a version.
# An s-file is as SVR4's: lines that start with a ^A (byte 1) say what follows:
#   ^Ah12345                      the sum of all bytes after this line, mod 65536
#   ^As 00001/00002/00003         a delta, newest first: lines inserted, deleted & unchanged
#   ^Ad D 1.2 24/01/31 12:00:00 root 2 1    its type (R once removed), SID, time, user, number & the number before it
#   ^Ai ^Ax ^Ag 3 4               numbers of deltas included, excluded & ignored by it
#   ^Am ^Ac                       an MR, a line of its comment
#   ^Ae                           ends the delta
#   ^Au .. ^AU                    who may make deltas, one a line
#   ^Af m name                    a flag
#   ^At .. ^AT                    descriptive text
#   ^AI 3 .. ^AE 3, ^AD 3 .. ^AE 3    the body: lines that delta 3 put in or took out
@include "opt.awk"
@include "date.awk"

function q(s) { gsub(/'/, "'\\''", s); return "'" s "'" }
# flag k, or "". Only looking at flag[k] would set it
function fl(k) { return (k in flag) ? flag[k] : "" }
function run(c) { return system(c) == 0 }
# the first line a command writes
function ask(c,   l) { l = ""; c | getline l; close(c); return l }
function err(f, m) { if (QUIET) return 0; fflush(); print TOOL ": " f ": " m > "/dev/stderr"; st = 1; return 0 }

# Operands to files[1..nfiles]: a dir stands for the s-files in it, & - alone for names from stdin.
# many is set when names should be written
function operands(   i, c, f) {
	if (optind >= ARGC) usage("a file is wanted")
	many = ARGC - optind > 1
	if (ARGC - optind == 1 && ARGV[optind] == "-") {
		many = 1
		while ((getline f < "/dev/stdin") > 0) if (isname(f) && run("test -r " q(f))) files[++nfiles] = f
		return
	}
	for (i = optind; i < ARGC; i++) {
		f = ARGV[i]
		if (run("test -d " q(f))) {
			many = 1
			c = "ls -d " q(f) "/s.* 2>/dev/null"
			while ((c | getline f) > 0) if (run("test -f " q(f) " && test -r " q(f))) files[++nfiles] = f
			close(c)
		} else files[++nfiles] = f
	}
}
function isname(f) { return f ~ /^(.*\/)?s\.[^\/]+$/ }
# sets DIR, with its /, & NAME, what's after s.
function names(f) {
	if (!isname(f)) return err(f, "not an SCCS file: its name has to start with s.")
	NAME = f
	sub(/^.*\//, "", NAME)
	DIR = substr(f, 1, length(f) - length(NAME))
	NAME = substr(NAME, 3)
	return 1
}
# who & when we are
function whoami(   c) {
	if (ME != "") return
	c = "id -un; id -G"
	c | getline ME
	c | getline MYGROUPS
	close(c)
}
function clock(   t, s) {
	t = ENVIRON["DATE_NOW"] != "" ? ENVIRON["DATE_NOW"] + 0 : now()
	civil(int(t / 86400))
	s = t % 86400
	TODAY = sprintf("%02d/%02d/%02d", Y % 100, M, D)
	TIME = sprintf("%02d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
}
# a file's mode as chmod takes it, or ""
function modeof(f,   s) {
	s = substr(ask("ls -ld " q(f) " 2>/dev/null"), 2, 9)
	if (s == "") return ""
	s = "u=" substr(s, 1, 3) ",g=" substr(s, 4, 3) ",o=" substr(s, 7, 3)
	gsub(/-/, "", s)
	return s
}

# Holds f's z-file, so no other tool changes it. unlock gives it back. The pid is written as 4 bytes
function lock() {
	ZFILE = DIR "z." NAME
	if (run("umask 222; set -C; { p=$PPID; printf \"$(printf '\\\\%03o' $((p & 255)) $((p >> 8 & 255)) $((p >> 16 & 255)) $((p >> 24)))\" >" q(ZFILE) "; } 2>/dev/null")) return 1
	err(DIR "s." NAME, "another tool is changing it, or " ZFILE " was left behind")
	ZFILE = ""
	return 0
}
function unlock() { if (ZFILE != "") run("rm -f " q(ZFILE)); ZFILE = "" }

function ords(   i) { if (!("a" in ORD)) for (i = 0; i < 256; i++) ORD[sprintf("%c", i)] = i }
# the bytes of s & its newline
function sum(s,   i, n, t) {
	n = length(s)
	t = 10
	for (i = 1; i <= n; i++) t += ORD[substr(s, i, 1)]
	return t
}

# Reads s-file f:
#   nd deltas by number: type sid day time by pred li ld lu, inc exc ign (numbers), mr & com (lines, each with a newline)
#   fl(letter), user[1..nuser], desc[1..ndesc] & body[1..nbody]. SUM is what the first line says & GOT what it should
# seq[SID] is the number of each delta that isn't removed
function readfile(f,   l, k, a, n, i) {
	split("", type); split("", sid); split("", day); split("", time); split("", by); split("", pred)
	split("", li); split("", ld); split("", lu); split("", inc); split("", exc); split("", ign); split("", mr); split("", com)
	split("", flag); split("", user); split("", desc); split("", body); split("", seq)
	nd = nuser = ndesc = nbody = GOT = n = 0
	ords()
	if ((i = getline l < f) <= 0) { close(f); return err(f, i ? "can't read it" : "it's empty") }
	if (l !~ /^\001h *[0-9]+$/) { close(f); return err(f, "not an SCCS file") }
	SUM = substr(l, 3) + 0
	while ((getline l < f) > 0) {
		GOT += sum(l)
		if (part == "body") { body[++nbody] = l; continue }
		if (substr(l, 1, 1) != "\001") {
			if (part == "users") user[++nuser] = l
			else if (part == "text") desc[++ndesc] = l
			else { n = -1; break }
			continue
		}
		k = substr(l, 2, 1)
		if (k == "s") a["s"] = substr(l, 4)
		else if (k == "d") {
			if (split(l, a1, " ") != 8 || a1[7] !~ /^[0-9]+$/) { n = -1; break }
			n = a1[7] + 0
			if (n > nd) nd = n
			type[n] = a1[2]; sid[n] = a1[3]; day[n] = a1[4]; time[n] = a1[5]; by[n] = a1[6]; pred[n] = a1[8] + 0
			split(a["s"], a1, "/")
			li[n] = a1[1] + 0; ld[n] = a1[2] + 0; lu[n] = a1[3] + 0
			if (type[n] == "D") seq[sid[n]] = n
		}
		else if (k == "i") inc[n] = substr(l, 4)
		else if (k == "x") exc[n] = substr(l, 4)
		else if (k == "g") ign[n] = substr(l, 4)
		else if (k == "m") mr[n] = mr[n] substr(l, 4) "\n"
		else if (k == "c") com[n] = com[n] substr(l, 4) "\n"
		else if (k == "u") part = "users"
		else if (k == "U") part = ""
		else if (k == "f") flag[substr(l, 4, 1)] = substr(l, 6)
		else if (k == "t") part = "text"
		else if (k == "T") part = "body"
		else if (k != "e") { n = -1; break }
	}
	close(f)
	i = part
	part = ""
	GOT %= 65536
	if (n < 0 || !nd || i != "body") return err(f, "it's damaged")
	return 1
}
# the same, but wants the sum to be right
function load(f) {
	if (!names(f) || !readfile(f)) return 0
	if (SUM != GOT) return err(f, "its sum is wrong, so it's damaged. admin -z makes a new one")
	return 1
}

function add(s) { OUT[++nout] = s; GOT += sum(s) }
function multi(k, s,   a, n, i) {
	n = split(s, a, "\n")
	for (i = 1; i < n; i++) add("\001" k " " a[i])
}
function cap(n) { return n > 99999 ? 99999 : n }
# Writes it back: to an x-file, which then takes the s-file's place. New ones are read-only
function save(f,   n, i, x, m, k) {
	ords()
	split("", OUT)
	nout = GOT = 0
	for (n = nd; n; n--) {
		if (!(n in type)) continue
		add(sprintf("\001s %05d/%05d/%05d", cap(li[n]), cap(ld[n]), cap(lu[n])))
		add("\001d " type[n] " " sid[n] " " day[n] " " time[n] " " by[n] " " n " " pred[n])
		if (inc[n] != "") add("\001i " inc[n])
		if (exc[n] != "") add("\001x " exc[n])
		if (ign[n] != "") add("\001g " ign[n])
		multi("m", mr[n])
		multi("c", com[n])
		add("\001e")
	}
	add("\001u")
	for (i = 1; i <= nuser; i++) add(user[i])
	add("\001U")
	for (i = 1; i <= 26; i++) {
		k = substr("abcdefghijklmnopqrstuvwxyz", i, 1)
		if (k in flag) add("\001f " k (fl(k) != "" ? " " fl(k) : ""))
	}
	add("\001t")
	for (i = 1; i <= ndesc; i++) add(desc[i])
	add("\001T")
	for (i = 1; i <= nbody; i++) add(body[i])
	x = DIR "x." NAME
	m = modeof(f)
	if (!run("rm -f " q(x) " && : >" q(x))) return err(x, "can't write it")
	printf "\001h%05d\n", GOT % 65536 > x
	for (i = 1; i <= nout; i++) print OUT[i] > x
	if (close(x)) { run("rm -f " q(x)); return err(x, "can't write it") }
	if (!run("chmod " (m == "" ? 444 : m) " " q(x) " && mv -f " q(x) " " q(f))) return err(f, "can't write it")
	return 1
}

# --- SIDs

function parts(s,   n, i) { n = split(s, P, "."); for (i = n + 1; i <= 4; i++) P[i] = 0; return n }
function goodsid(s) { return s ~ /^[1-9][0-9]*(\.[1-9][0-9]*(\.[1-9][0-9]*(\.[1-9][0-9]*)?)?)?$/ }
# Which SID the part s means, as the table in get's page has it, or "" if there's none.
# top is for -t: the newest delta it could be
function choose(s, top,   n, k, i, r, l, best, br, bl, bs) {
	if (s == "" && ("d" in flag)) s = fl("d")
	k = s == "" ? 0 : parts(s)
	r = P[1] + 0; l = P[2] + 0; i = P[3] + 0
	if (k == 4 || (k == 2 && !top)) return s in seq ? s : ""
	if (top && k) {
		for (n = nd; n; n--) if (type[n] == "D" && index(sid[n] ".", s ".") == 1) return sid[n]
		if (k > 1) return ""
	}
	best = ""
	for (n = 1; n <= nd; n++) {
		if (type[n] != "D") continue
		if (k == 3) { if (parts(sid[n]) == 4 && P[1] == r && P[2] == l && P[3] == i && P[4] > bs + 0) { bs = P[4]; best = sid[n] } }
		# the last of the trunk, or of its part up to release r
		else if (parts(sid[n]) == 2 && (!k || P[1] <= r) && (P[1] > br + 0 || (P[1] == br && P[2] > bl + 0))) { br = P[1]; bl = P[2]; best = sid[n] }
	}
	return best
}
# The SID of a delta made on t, when s was asked for. taken has those that are promised already
function newsid(t, s, branch,   n, k, r, l, b, e, i, more, mr1) {
	branch = branch && ("b" in flag)
	if (s == "" && ("d" in flag)) s = fl("d")
	k = parts(t); r = P[1]; l = P[2]; b = P[3]; e = P[4]
	for (i in seq) {
		n = parts(i)
		if (n == 2 && P[1] > mr1) mr1 = P[1]
		if (k == 2 && n == 2 && (P[1] > r || (P[1] == r && P[2] > l))) more = 1
	}
	if (k == 4 && ((r "." l "." b "." e + 1) in seq)) more = 1
	i = k == 2 ? r "." l + 1 : r "." l "." b "." e + 1
	if (s ~ /^[0-9]+$/ && s + 0 > mr1 && !branch) i = s + 0 ".1"
	if (!branch && !more && !(i in taken)) return i
	b = 0
	for (i in seq) if (parts(i) == 4 && P[1] == r && P[2] == l && P[3] > b) b = P[3]
	for (i in taken) if (parts(i) == 4 && P[1] == r && P[2] == l && P[3] > b) b = P[3]
	return r "." l "." b + 1 ".1"
}
# The deltas in a list like 1.2,1.4-1.6, as their numbers. BADLIST is set when one isn't there
function numbers(s,   a, n, i, e, f, r, x) {
	r = BADLIST = ""
	n = split(s, a, ",")
	for (i = 1; i <= n; i++) {
		gsub(/ /, "", a[i])
		x = index(a[i], "-")
		f = choose(x ? substr(a[i], 1, x - 1) : a[i])
		e = x ? choose(substr(a[i], x + 1)) : f
		if (f == "" || e == "") { BADLIST = a[i] ": there's no such delta"; return "" }
		f = seq[f]
		for (e = seq[e]; e > f; e = pred[e]) r = r " " e
		if (e != f) { BADLIST = a[i] ": the first isn't an ancestor of the second"; return "" }
		r = r " " e
	}
	return substr(r, 2)
}

# --- Versions

# a delta's time as a number that sorts
function when(d, t) {
	d = (substr(d, 1, 2) < 69 ? 20 : 19) d t
	gsub(/[^0-9]/, "", d)
	return d
}
# -c's time, with what's left out as late as it can be, or "" if it's bad
function cutoff(s,   a, n, i, m) {
	gsub(/[^0-9]+/, " ", s)
	n = split(s, m, " ")
	s = ""
	# 1 digit alone is a number too
	for (i = 1; i <= n; i++) s = s (length(m[i]) % 2 ? "0" : "") m[i]
	n = length(s)
	if (n < 2 || n > 12) return ""
	for (i = 1; i <= 6; i++) if ((a[i] = substr(s, 2 * i - 1, 2)) != "") a[i] += 0
	Y = (a[1] < 69 ? 2000 : 1900) + a[1]
	if (a[2] == "") a[2] = 12
	if (a[2] < 1 || a[2] > 12) return ""
	if (a[3] == "") a[3] = a[2] == 2 ? 28 + leap(Y) : 30 + (a[2] + int(a[2] / 8)) % 2
	if (a[4] == "") a[4] = 23
	if (a[5] == "") a[5] = 59
	if (a[6] == "") a[6] = 59
	return sprintf("%04d%02d%02d%02d%02d%02d", Y, a[2], a[3], a[4], a[5], a[6])
}
function mark(l, w,   a, n, i) {
	n = split(l, a, " ")
	for (i = 1; i <= n; i++) if (!(a[i] in why)) why[a[i]] = w
}
# Sets on[] for the deltas that make up number t, with those in lists i & x put in & left out, & none after time cut.
# why[] says why one is or isn't: I X G C. Newer deltas have the say over older ones
function apply(t, i, x, cut,   n) {
	split("", on); split("", why)
	mark(x, "X")
	mark(i, "I")
	for (n = nd; n; n--) {
		if (type[n] != "D") continue
		if (n == t) t = pred[n]
		else if (why[n] != "I") continue
		if (why[n] == "X" || why[n] == "G") continue
		if (cut != "" && when(day[n], time[n]) > cut) { why[n] = "C"; continue }
		on[n] = 1
		mark(inc[n], "I")
		mark(exc[n], "X")
		mark(ign[n], "G")
	}
}
# Goes over the body with on[] as set: text[1..ntext] are the lines in it, from[] the number of the delta that put each
# there & at[] its line in the body. Of the blocks a line is in, the newest that has a say decides: a delta that's
# on puts in or takes out its lines, & one that's off only keeps its own out
function weave(   i, j, l, k, n, s, v, keep, top) {
	split("", text); split("", from); split("", at)
	ntext = n = 0
	keep = 0
	for (i = 1; i <= nbody; i++) {
		l = body[i]
		if (substr(l, 1, 1) != "\001") {
			if (keep) { text[++ntext] = l; from[ntext] = top; at[ntext] = i }
			continue
		}
		k = substr(l, 2, 1)
		l = substr(l, 4) + 0
		if (k == "E") {
			for (j = 1; j <= n && s[j] != l; j++);
			if (j <= n) { for (; j < n; j++) { s[j] = s[j + 1]; v[j] = v[j + 1] } n-- }
		} else if (k == "I" || (l in on)) {
			for (j = ++n; j > 1 && s[j - 1] < l; j--) { s[j] = s[j - 1]; v[j] = v[j - 1] }
			s[j] = l
			v[j] = k == "I" && (l in on)
		}
		top = s[1]
		keep = n && v[1]
	}
}

# --- The p-file, which has a line for each get -e: old SID, new SID, user, day, time & maybe -i & -x

function readp(   f, l) {
	np = 0
	split("", pline); split("", taken)
	f = DIR "p." NAME
	while ((getline l < f) > 0) if (split(l, a1, " ") >= 5) { pline[++np] = l; taken[a1[2]] = a1[1] }
	close(f)
}
# writes it, without line skip. With none left there's no file
function writep(skip,   f, t, i, n) {
	f = DIR "p." NAME
	t = DIR "q." NAME
	for (i = 1; i <= np; i++) if (i != skip) { print pline[i] > t; n++ }
	if (!n) return run("rm -f " q(f))
	close(t)
	return run("chmod 644 " q(t) " && mv -f " q(t) " " q(f))
}
# our line that has SID s as its old or new one. 0 with an error if there isn't just one
function pick(f, s,   i, n, r) {
	whoami()
	for (i = 1; i <= np; i++) {
		split(pline[i], a1, " ")
		if (a1[3] == ME && (s == "" || a1[1] == s || a1[2] == s)) { n++; r = i }
	}
	if (n == 1) { split(pline[r], PF, " "); return r }
	return err(f, n ? "there's more than one get -e, so -r has to say which" : "there's no get -e " (s == "" ? "of it" : "with SID " s) " by you")
}

# whether number n of release r (& SID s) is locked by the l flag
function locked(s,   a, n, i) {
	if (!("l" in flag)) return 0
	parts(s)
	n = split(fl("l"), a, /[ ,]+/)
	for (i = 1; i <= n; i++) if (a[i] == "a" || a[i] == P[1] || a[i] == P[1] "." P[2] || a[i] == s) return 1
	return 0
}
# whether we may make delta s
function allowed(f, s,   i, u, no, yes, any, g) {
	whoami()
	g = " " MYGROUPS " "
	for (i = 1; i <= nuser; i++) {
		u = user[i]
		no = sub(/^!/, "", u)
		if (!no) any = 1
		if (u == ME || index(g, " " u " ")) { if (no) return err(f, "you may not make deltas"); yes = 1 }
	}
	if (any && !yes) return err(f, "you aren't on the list of who may make deltas")
	parts(s)
	if (P[1] < (fl("f") != "" ? fl("f") : 1) + 0) return err(f, "release " P[1] " is below the floor")
	if (P[1] > (fl("c") != "" ? fl("c") : 9999) + 0) return err(f, "release " P[1] " is over the ceiling")
	return 1
}

# --- ID keywords

function modname() { return fl("m") != "" ? fl("m") : NAME }
function haskey(l) { return l ~ /%[ABCDEFGHILMPQRSTUWYZ]%/ }
# whether the keywords there are will do. If not it's an error with the i flag, & else only said
function wantkeys(f, found) {
	if (found) return 1
	if ("i" in flag) return err(f, "no id keywords")
	fflush()
	print "No id keywords" > "/dev/stderr"
	return 1
}

# --- Comments & MRs

# Lines from stdin up to one with no \ at its end
function typed(prompt,   l, r) {
	if (run("test -t 0")) { printf "%s", prompt; fflush() }
	r = ""
	while ((getline l < "/dev/stdin") > 0) {
		if (l !~ /\\$/) return r l
		r = r substr(l, 1, length(l) - 1) "\n"
	}
	return r
}
# words, one a line
function wordlines(s,   a, n, i, r) {
	n = split(s, a, /[ \t\n]+/)
	for (i = 1; i <= n; i++) if (a[i] != "") r = r a[i] "\n"
	return r
}
# asks the v flag's program about MRs m
function validmrs(f, m,   a, n, i, c) {
	if (m == "") return err(f, "an MR is wanted")
	if (fl("v") == "") return 1
	c = q(fl("v")) " " q(modname())
	n = split(m, a, "\n")
	for (i = 1; i < n; i++) c = c " " q(a[i])
	return run(c) ? 1 : err(f, "the MRs aren't valid")
}
