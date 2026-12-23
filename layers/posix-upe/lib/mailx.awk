# mailx: see user/mailx, which runs this. Vars: lib, the dir we're in, tty & outtty, whether stdin & stdout are terminals
@include "opt.awk"
@include "tmpdir.awk"

# The mailbox: its lines are L, & message i has those from A[i], its From line, to Z[i], with the empty line that ends its
# header at M[i]. ST[i] is its state: new, unread or read. DEL, SAVED, KEEP & TOMBOX have those deleted, saved, preserved
# & sent to mbox by a command. dot is the current message, & seen whether it was shown.
# V has the variables that are set, W the words of a command & Q the same with their quotes.
# The text that's being written is in T, nt lines, & who it's to in To, Cc & Bcc, with commas

BEGIN {
	TOOL = "mailx"; optind = 1
	me = ENVIRON["LOGNAME"] != "" ? ENVIRON["LOGNAME"] : "root"
	home = ENVIRON["HOME"] != "" ? ENVIRON["HOME"] : "/"
	sub(/\/+$/, "", home)
	top = "WAXBIN" in ENVIRON ? ENVIRON["WAXBIN"] "/.." : ""
	inbox = ENVIRON["MAIL"] != "" ? ENVIRON["MAIL"] : top "/var/mail/root"
	V["asksub"]; V["header"]; V["save"]
	V["prompt"] = "? "; V["escape"] = "~"; V["indentprefix"] = "\t"; V["toplines"] = 5
	V["DEAD"] = home "/dead.letter"; V["MBOX"] = home "/mbox"
	V["EDITOR"] = "ed"; V["VISUAL"] = "vi"; V["PAGER"] = "more"; V["SHELL"] = "sh"; V["LISTER"] = "ls"
	while ((o = opt("EeFfHiNns:u:")) != "") {
		if (o == "s") { subj = optarg; hassubj = 1 }
		else if (o == "u") user = optarg
		else O[o] = 1
	}
	if ("i" in O) V["ignore"]
	if ("N" in O) delete V["header"]
	n = split("DEAD EDITOR MBOX LISTER PAGER SHELL VISUAL", a, " ")
	for (i = 1; i <= n; i++) if (ENVIRON[a[i]] != "") V[a[i]] = ENVIRON[a[i]]
	if (user != "" && !islocal(user)) die(user ": no such user")
	if ("e" in O) exit !hasmail(inbox)
	sending = optind < ARGC && !("f" in O)
	if (!sending && (hassubj || "E" in O)) usage("no address")
	starting = 1
	if (!("n" in O)) sourcefile(top "/etc/mailx.rc", 1)
	sourcefile(ENVIRON["MAILRC"] != "" ? ENVIRON["MAILRC"] : home "/.mailrc", 1)
	starting = 0
	if (sending) {
		list = ""
		for (i = optind; i < ARGC; i++) list = join(list, unalias(ARGV[i]))
		newtext(list, "", subj)
		compose(tty)
		exit st
	}
	receive()
	exit st
}

function die(m) { print "mailx: " m > "/dev/stderr"; exit 1 }
# a command that fails doesn't make mailx fail
function oops(m) { print m > "/dev/stderr"; bad = 1; return 0 }
function nofile(m) { oops(m); return "" }
# variable k, or "". Looking at V[k] itself would set it
function val(k) { return k in V ? V[k] : "" }
# s as one word for sh
function q(s) { gsub(/'/, "'\\''", s); return "'" s "'" }
function join(a, b) { return a == "" ? b : b == "" ? a : a ", " b }
# what sh runs so that $SHELL runs cmd
function shcmd(cmd) {
	cmd = tty ? q(lib "/mailx/line") " -r " q(V["SHELL"]) " " q(cmd) : q(V["SHELL"]) " -c -- " q(cmd)
	return here != "" ? "cd " q(here) " && " cmd : cmd
}
function run(cmd) { fflush(); return system(shcmd(cmd)) }
# the file for text that others are to read or change. It has a dir of its own, till rmtmp
function tmpname() {
	if (tmpf == "") {
		tmpd = tmpdir("mailx")
		# nothing can be written there, so that fails when there's no dir
		tmpf = (tmpd != "" ? tmpd : "/dev/null") "/mail"
	}
	return tmpf
}
function rmtmp() {
	if (tmpd != "") system("rm -rf " q(tmpd))
	tmpd = tmpf = ""
}
function nowrite() { oops("can't write a temporary file"); rmtmp(); return 0 }

# the next line of input in LN: 1, or 0 at the end & -1 on ^C. ask is shown first, & on a terminal the line starts as was
function readln(ask, was,   c, r) {
	printf "%s", ask
	fflush()
	if (!tty) return (getline LN < "-") > 0
	c = q(lib "/mailx/line") (was != "" ? " -e " q(was) : "")
	LN = ""
	c | getline LN
	close(c)
	r = substr(LN, 1, 1)
	LN = substr(LN, 2)
	if (r == "I") print ""
	return r == "L" ? 1 : r == "I" ? -1 : 0
}

# Addresses

# those in s to a, the bare ones, & how many. Commas split them, & blanks too when none has a <
function addrs(s, a,   n, i, c, w, depth, quoted, angle, bare, out) {
	n = 0
	angle = s ~ /</
	s = s ","
	w = ""
	for (i = 1; i <= length(s); i++) {
		c = substr(s, i, 1)
		if (quoted) {
			if (c == "\\") w = w c substr(s, ++i, 1)
			else { w = w c; if (c == "\"") quoted = 0 }
		} else if (depth) { if (c == "(") depth++; else if (c == ")") depth-- }
		else if (c == "(") depth = 1
		else if (c == "\"") { quoted = 1; w = w c }
		else if (c == "," || !angle && c ~ /[ \t\n]/) {
			if (match(w, /<[^>]*>/)) w = substr(w, RSTART + 1, RLENGTH - 2)
			gsub(/^[ \t\n]+|[ \t\n]+$/, "", w)
			if (w != "") a[++n] = w
			w = ""
		} else w = w c
	}
	return n
}
function login(a) { sub(/@.*/, "", a); return a }
function islocal(a,   host, c) {
	if (a ~ /@/) {
		host = tolower(a)
		sub(/.*@/, "", host)
		if (node == "") { c = "uname -n"; c | getline node; close(c); node = tolower(node) }
		if (host != "localhost" && host != node) return 0
	}
	a = login(a)
	return a == me || a == "root"
}
# whether two addresses are the same
function same(a, b) {
	a = tolower(a); b = tolower(b)
	if (islocal(a) && islocal(b)) return 1
	if ("allnet" in V) { a = login(a); b = login(b) }
	return a == b
}
function isme(a,   n, i, alt) {
	if (islocal(a)) return 1
	n = split(Alt, alt, " ")
	for (i = 1; i <= n; i++) if (same(a, alt[i])) return 1
	return 0
}
# s with aliases as what they stand for. \name is only name
function unalias(s,   a, n, i, r) {
	n = addrs(s, a)
	r = ""
	for (i = 1; i <= n; i++) r = join(r, unalias1(a[i], " "))
	return r
}
function unalias1(w, had,   a, n, i, r) {
	if (w ~ /^\\/) return substr(w, 2)
	if (!(w in Alias) || index(had, " " w " ")) return w
	n = split(Alias[w], a, " ")
	r = ""
	for (i = 1; i <= n; i++) r = join(r, unalias1(a[i], had w " "))
	return r
}
# list s without those in not, twice the same, or, with nome, us
function prune(s, not, nome,   a, b, n, m, i, j, r) {
	n = addrs(s, a)
	m = addrs(not, b)
	r = ""
	for (i = 1; i <= n; i++) {
		if (nome && isme(a[i])) continue
		for (j = 1; j <= m; j++) if (same(a[i], b[j])) break
		if (j <= m) continue
		b[++m] = a[i]
		r = join(r, a[i])
	}
	return r
}

# Reading a mailbox

function hasmail(f,   l, r) {
	r = 0
	while ((getline l < f) > 0) if (l != "") { r = 1; break }
	close(f)
	return r
}
# 0 when there's no such file, or it has nothing
function load(f,   l, was, s, i) {
	split("", L); split("", A); split("", M); split("", Z); split("", ST)
	split("", DEL); split("", SAVED); split("", KEEP); split("", TOMBOX)
	nl = nm = dot = seen = 0
	box = f
	issys = f == inbox
	was = ""
	while ((getline l < f) > 0) {
		L[++nl] = l
		if (l ~ /^From / && was == "") { if (nm) Z[nm] = nl - 1; A[++nm] = nl; M[nm] = 0 }
		else if (nm && l == "" && !M[nm]) M[nm] = nl
		was = l
	}
	close(f)
	if (nm) Z[nm] = nl
	for (i = 1; i <= nm; i++) {
		# the empty line before the next message isn't part of it
		if (!M[i]) { M[i] = Z[i] + 1 }
		while (Z[i] > M[i] && L[Z[i]] == "") Z[i]--
		s = field(i, "status")
		ST[i] = s ~ /R/ ? "read" : s ~ /O/ ? "unread" : "new"
	}
	for (i = 1; i <= nm && !dot; i++) if (ST[i] == "new") dot = i
	for (i = 1; i <= nm && !dot; i++) if (ST[i] == "unread") dot = i
	if (!dot && nm) dot = 1
	return nm > 0
}
# header field name of message i, on one line
function field(i, name,   k, r, on, c) {
	r = ""
	for (k = A[i] + 1; k < M[i] && k <= Z[i]; k++) {
		if (L[k] ~ /^[ \t]/) { if (on) { c = L[k]; sub(/^[ \t]+/, " ", c); r = r c }; continue }
		on = 0
		c = index(L[k], ":")
		if (tolower(substr(L[k], 1, c - 1)) == name) { on = 1; r = join(r, substr(L[k], c + 1)); sub(/^[ \t]+/, "", r) }
	}
	return r
}
function sender(i,   a, f) {
	if (addrs(field(i, "from"), a)) return a[1]
	split(L[A[i]], f, " ")
	return f[2]
}
function size(i,   k, n) {
	n = 0
	for (k = A[i]; k <= Z[i]; k++) n += length(L[k]) + 1
	return n
}

# Writing messages. out is a command to give the text to, or "" for stdout

function put(s, out) { if (out == "") print s; else print s | out }
# whether field name is shown
function shown(name) {
	name = tolower(name)
	if (nretain) return name in Retain
	return !(name in Ignore)
}
# the lines of message i as they're shown, to P. how is all, some for only the fields that are shown, or text for no header.
# Gives how many
function lines(i, how, P,   k, n, on) {
	n = 0
	if (how != "text") {
		P[++n] = L[A[i]]
		on = 1
		for (k = A[i] + 1; k < M[i] && k <= Z[i]; k++) {
			if (L[k] !~ /^[ \t]/) on = how == "all" || shown(substr(L[k], 1, index(L[k], ":") - 1))
			if (on) P[++n] = L[k]
		}
		P[++n] = ""
	}
	for (k = M[i] + 1; k <= Z[i]; k++) P[++n] = L[k]
	return n
}
# message i as a mailbox has it. mark is what its Status says, or "" to leave that
function store(i, mark, out,   k, done) {
	for (k = A[i]; k <= Z[i]; k++) {
		if (k < M[i] && mark != "" && tolower(L[k]) ~ /^status:/) continue
		if (k == M[i] && mark != "") put("Status: " mark, out)
		put(L[k], out)
		done = k >= M[i]
	}
	if (!done) { if (mark != "") put("Status: " mark, out); put("", out) }
	put("", out)
}
# what gives n lines to $PAGER, or "" when they aren't many
function pager(n,   most) {
	if (!outtty || !("crt" in V)) return ""
	most = V["crt"] != "" ? V["crt"] + 0 : screen()
	return n > most ? shcmd(V["PAGER"]) : ""
}
function screen() {
	if (val("screen") + 0 > 0) return int(V["screen"])
	return ENVIRON["LINES"] > 6 ? ENVIRON["LINES"] - 4 : 20
}

function show(i, how,   P, n, k, out) {
	n = lines(i, how, P)
	out = pager(n)
	put("Message " i ":", out)
	for (k = 1; k <= n; k++) put(P[k], out)
	if (out != "") close(out)
	wasread(i)
	setdot(i, 1)
}
function wasread(i) { if (ST[i] != "read") ST[i] = "read" }
function setdot(i, was) { if (dot != i) seen = 0; dot = i; if (was) seen = 1 }

function summary(i,   s, f, who, mark) {
	mark = i in DEL ? "D" : i in SAVED ? "*" : i in KEEP ? "P" : i in TOMBOX ? "M" : ST[i] == "new" ? "N" : ST[i] == "unread" ? "U" : "R"
	split(L[A[i]], f, " ")
	who = sender(i)
	if ("showto" in V && isme(who)) who = "To " field(i, "to")
	s = sprintf("%s%s%3d %-18.18s %s %s %2s %5.5s %4d/%-5d %s", i == dot ? ">" : " ", mark, i, who, f[3], f[4], f[5], f[6], Z[i] - A[i] + 1, size(i), field(i, "subject"))
	print substr(s, 1, (ENVIRON["COLUMNS"] > 20 ? ENVIRON["COLUMNS"] : 80) - 1)
}
# the page of the list that message i is on
function headers(i,   k, n, at, p) {
	# those deleted aren't shown, so pages are counted without them
	p = screen()
	n = 0
	for (k = 1; k < i; k++) if (!(k in DEL)) n++
	at = int(n / p) * p
	n = 0
	for (k = 1; k <= nm; k++) {
		if (k in DEL) continue
		if (n >= at && n < at + p) { if (n == at) first = k; summary(k) }
		n++
	}
	if (!n) print "No messages"
}
function status_(   i, c, n) {
	c = n = 0
	for (i = 1; i <= nm; i++) { if (ST[i] == "new") n++; if (ST[i] == "unread") c++ }
	print "\"" box "\": " nm " message" (nm == 1 ? "" : "s") (n ? " " n " new" : "") (c ? " " c " unread" : "")
}

# Files

# adds what's put to it to file f
function adder(f) { return "cat >>" q(f) }
# the path for a file name, whose word has its quotes in raw
function path(w, raw,   c, d) {
	if (raw == "%") return inbox
	if (raw ~ /^%./) return islocal(substr(w, 2)) ? inbox : nofile(substr(w, 2) ": no such user")
	if (raw == "#") return lastbox != "" ? lastbox : nofile("no previous file")
	if (raw == "&") return V["MBOX"]
	if (raw ~ /^\+/ && (d = folder()) != "") { w = d "/" substr(w, 2); raw = q(d "/") substr(raw, 2) }
	if (raw ~ /[$*?`~[]/ && raw !~ /[;|&()<>]/) {
		c = "printf '%s\\n' " raw
		if ((c | getline w) <= 0) w = ""
		close(c)
	}
	return w
}
function folder(   d) {
	d = val("folder")
	if (d == "") return ""
	return d ~ /^\// ? d : home "/" d
}
# where a file to record in is
function recfile(f) {
	return f !~ /^\// && "outfolder" in V && folder() != "" ? folder() "/" f : f
}

# ends with this mailbox, as quit does. 0 when it can't be written
function finish(   i, k, t, n, s, held, kept, left, add, old) {
	if (!nm) return 1
	n = 0
	t = "cat >" q(tmpname())
	printf "" | t
	# where each goes: h stays, m goes to mbox
	for (i = 1; i <= nm; i++) {
		if (i in DEL) { n++; continue }
		s = "h"
		if (issys) {
			if (i in KEEP) s = "h"
			else if (i in SAVED) s = "keepsave" in V ? "m" : ""
			else if (i in TOMBOX) s = TOMBOX[i] == "touch" && "hold" in V ? "h" : "m"
			else if (ST[i] == "read") s = "hold" in V ? "h" : "m"
		}
		if (s == "m") add = add " " i
		if (s == "h") { store(i, ST[i] == "read" ? "RO" : "O", t); left++ }
		else n++
	}
	# what came since we read it stays
	k = 0
	while ((getline s < box) > 0) if (++k > nl) { print s | t; left += s != "" }
	close(box)
	if (close(t)) return nowrite()
	if (add != "" && !tombox(add)) { rmtmp(); return 0 }
	s = left || "keep" in V ? "cat " q(tmpname()) " >" q(box) : "rm -f " q(box)
	if (system(s)) return oops(box ": not written. It's in " tmpname())
	rmtmp()
	return 1
}
# puts the messages in list in mbox, first unless append is set
function tombox(list,   a, n, i, out, f, t) {
	n = split(list, a, " ")
	f = V["MBOX"]
	t = tmpname() ".m"
	out = "append" in V ? adder(f) : "cat >" q(t)
	for (i = 1; i <= n; i++) store(a[i], "RO", out)
	i = close(out)
	if (!i && !("append" in V)) {
		i = system("if [ -f " q(f) " ]; then cat " q(f) " >>" q(t) "; fi && cat " q(t) " >" q(f))
		system("rm -f " q(t))
	}
	if (i) return oops(f ": not written")
	print "Moved " n " message" (n == 1 ? "" : "s") " to " f
	return 1
}

# Commands

# splits s to W & Q. Gives how many
function words(s,   n, c, w, r, i, e, any) {
	split("", W); split("", Q)
	n = 0
	w = r = ""
	for (i = 1; i <= length(s); i++) {
		c = substr(s, i, 1)
		if (c ~ /[ \t]/) {
			if (any) { W[++n] = w; Q[n] = r }
			w = r = ""
			any = 0
			continue
		}
		any = 1
		if (c == "\\" && i < length(s)) { w = w substr(s, ++i, 1); r = r c substr(s, i, 1); continue }
		if (c == "\"" || c == "'") {
			e = index(substr(s, i + 1), c)
			if (e) { w = w substr(s, i + 1, e - 1); r = r q(substr(s, i + 1, e - 1)); i += e; continue }
			# one without its other is only a char
			r = r "\\"
		}
		w = w c
		r = r c
	}
	if (any) { W[++n] = w; Q[n] = r }
	return n
}

# the messages the words from..to name, to N in order. del is whether they're deleted ones. none is what to take
# when there are no words, 0 being the current one. Gives how many, or 0 having said why
function msgs(from, to, del, none,   i, k, w, a, b, set, any) {
	split("", N)
	if (from > to) {
		if (none) { N[1] = none; return 1 }
		if (!dot || (dot in DEL) != del) return oops("No applicable messages")
		N[1] = dot
		return 1
	}
	for (i = from; i <= to; i++) {
		w = W[i]
		any = 0
		if (w ~ /^([0-9]+|[.^$])(-([0-9]+|[.^$]))?$/) {
			a = w; b = w
			if (match(w, /.-/)) { a = substr(w, 1, RSTART); b = substr(w, RSTART + 2) }
			a = place(a, del); b = place(b, del)
			if (a < 1 || b > nm || b < a) return oops(w ": no such message")
			for (k = a; k <= b; k++) if ((k in DEL) == del) any = set[k] = 1
			if (!any && a == b) return oops(a (del ? ": not deleted" : ": deleted"))
		} else if (w == "+" || w == "-") {
			for (k = dot + (w "1"); k >= 1 && k <= nm; k += w "1") if ((k in DEL) == del) { any = set[k] = 1; break }
		} else for (k = 1; k <= nm; k++) if (((k in DEL) == del || w == ":d") && fits(k, w)) any = set[k] = 1
		if (!any) return oops(w ": no applicable messages")
	}
	any = 0
	for (k = 1; k <= nm; k++) if (k in set) N[++any] = k
	return any
}
function place(w, del,   k) {
	if (w == ".") return dot
	if (w == "$") return nm
	if (w == "^") { for (k = 1; k <= nm; k++) if ((k in DEL) == del) return k; return 0 }
	return w + 0
}
function fits(k, w,   c) {
	if (w == "*") return 1
	if (w ~ /^\//) return index(tolower(field(k, "subject")), tolower(substr(w, 2))) > 0
	if (w ~ /^:.$/) {
		c = substr(w, 2)
		if (c == "d") return k in DEL
		if (c == "n") return ST[k] == "new"
		if (c == "r") return ST[k] == "read"
		if (c == "u") return ST[k] == "unread"
		if (c == "o") return ST[k] != "new" && ST[k] != "read"
		return 0
	}
	c = sender(k)
	return same(c, w) || w !~ /@/ && tolower(login(c)) == tolower(w)
}

function commands() {
	return "alias:a alternates:alt cd:cd chdir:ch copy:c Copy:C delete:d discard:di dp:dp dt:dt echo:ec edit:e else:el endif:en exit:ex " \
		"file:fi folder:fold folders:folders followup:fo Followup:F from:f group:g headers:h help:hel hold:ho if:i ignore:ig " \
		"list:l mail:m mbox:mb next:n pipe:pi preserve:pre print:p Print:P quit:q reply:r Reply:R respond:r Respond:R retain:ret " \
		"save:s Save:S set:se shell:sh size:si source:so top:to touch:tou type:t Type:T unalias:una undelete:u unset:uns visual:v " \
		"write:w xit:x z:z"
}
# the whole name of command w, or ""
function whole(w,   a, n, i, c) {
	n = split(commands(), a, " ")
	for (i = 1; i <= n; i++) {
		split(a[i], c, ":")
		if (index(c[1], w) == 1 && length(w) >= length(c[2])) return c[1]
	}
	return ""
}

# runs one command line. done is set when mailx is to end
function docmd(s,   w, n, i, k, f, c, raw) {
	sub(/^[ \t]+/, "", s)
	if (s ~ /^#/) return
	if (match(s, /^[A-Za-z]+/)) { w = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1) }
	else if (s ~ /^[!=?|]/) { w = substr(s, 1, 1); s = substr(s, 2) }
	else if (s == "" && starting) return
	else w = "next"
	c = w ~ /^[!=?|]$/ ? w : whole(w)
	if (c == "") return oops(w ": not a command. ? lists them")
	if (skipping && c !~ /^(if|else|endif)$/) return
	raw = s
	sub(/^[ \t]+/, "", raw)
	if (starting && (c == "!" || c ~ /^(edit|hold|mail|preserve|[Rr]eply|[Rr]espond|Save|shell|visual|Copy|[Ff]ollowup)$/))
		return oops(c ": not in a start-up file")
	if (c == "!") { dobang(raw); print "!"; return }
	n = words(s)
	if (c == "|" || c == "pipe") return dopipe(n)
	if (c == "?" || c == "help") return help()
	if (c == "=") { print dot; return }
	if (c == "alias" || c == "group") return doalias(n)
	if (c == "alternates") {
		if (!n) print Alt
		else { Alt = ""; for (i = 1; i <= n; i++) Alt = Alt (i > 1 ? " " : "") W[i] }
	} else if (c == "cd" || c == "chdir") docd(n)
	else if (c == "copy" || c == "save" || c == "write") {
		if (!n) f = c == "write" ? "" : V["MBOX"]
		else f = path(W[n], Q[n])
		if (f == "") return oops("no file")
		if ((n = msgs(1, n - 1, 0))) savemsgs(n, f, c)
	} else if (c == "Copy" || c == "Save") {
		if ((n = msgs(1, n, 0))) savemsgs(n, recfile(login(sender(N[1]))), tolower(c))
	} else if (c ~ /^(delete|dp|dt)$/) dodelete(n, c)
	else if (c == "undelete") doundelete(n)
	else if (c == "discard" || c == "ignore") {
		for (i = 1; i <= n; i++) Ignore[tolower(W[i])]
		if (!n) names(Ignore)
	} else if (c == "retain") {
		for (i = 1; i <= n; i++) if (!(tolower(W[i]) in Retain)) { Retain[tolower(W[i])]; nretain++ }
		if (!n) names(Retain)
	} else if (c == "echo") { for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? " " : ""), W[i]; print "" }
	else if (c == "edit" || c == "visual") {
		n = msgs(1, n, 0)
		for (i = 1; i <= n; i++) {
			for (k = A[N[i]]; k <= Z[N[i]]; k++) print L[k] > tmpname()
			close(tmpname())
			run(V[c == "edit" ? "EDITOR" : "VISUAL"] " " q(tmpname()))
			rmtmp()
			setdot(N[i], 0)
		}
	} else if (c == "exit" || c == "xit") done = 2
	else if (c == "quit") done = 1
	else if (c == "file" || c == "folder") {
		if (!n) return status_()
		if ((f = cwd(path(W[1], Q[1]))) == "") return
		if (f != inbox && system("[ -r " q(f) " ] && [ ! -d " q(f) " ]")) return oops(f ": can't read it")
		if (!finish()) return
		lastbox = box
		load(f)
		status_()
		if ("header" in V && nm) headers(dot)
	} else if (c == "folders") {
		if (folder() == "") return oops("folder isn't set")
		run(V["LISTER"] " " q(folder()))
	} else if (c == "from") {
		n = msgs(1, n, 0)
		if (n) setdot(N[n], 0)
		for (i = 1; i <= n; i++) summary(N[i])
	} else if (c == "headers") {
		if (n) { if (!msgs(1, n, 0)) return; dot = N[1]; headers(dot); if (first != dot) { seen = 0; dot = first } else seen = 0 }
		else headers(dot)
	} else if (c == "z") {
		i = 0
		k = 0
		for (f = 1; f < dot; f++) if (!(f in DEL)) i++
		i += (W[1] == "-" ? -1 : 1) * screen()
		if (W[1] == "-" && i < 0 && dot > screen()) i = 0
		for (f = 1; f <= nm; f++) if (!(f in DEL) && k++ == int(i / screen()) * screen()) break
		if (i < 0 || f > nm) return oops(W[1] == "-" ? "On the first screenful" : "On the last screenful")
		setdot(f, 0)
		headers(f)
	} else if (c == "hold" || c == "preserve" || c == "mbox" || c == "touch") {
		if (!issys) return oops(c ": only for the system mailbox")
		n = msgs(1, n, 0)
		for (i = 1; i <= n; i++) {
			k = N[i]
			delete KEEP[k]; delete TOMBOX[k]
			if (c == "hold" || c == "preserve") { KEEP[k]; delete SAVED[k] }
			else TOMBOX[k] = c
			setdot(k, 1)
		}
	} else if (c == "if") {
		if (W[1] !~ /^[rRsS]/) return oops("if: s or r")
		if (incond) return oops("if in an if")
		incond = 1
		skipping = tolower(substr(W[1], 1, 1)) != (sending ? "s" : "r")
	} else if (c == "else") { if (!incond) return oops("else without if"); skipping = !skipping }
	else if (c == "endif") { if (!incond) return oops("endif without if"); incond = skipping = 0 }
	else if (c == "list") { s = commands(); gsub(/:[A-Za-z]+/, "", s); print s " ! # = ? |" }
	else if (c == "mail") {
		if (!n) return oops("mail: no address")
		newtext(unalias(raw), "", "")
		compose(1)
	} else if (c == "next") donext(n)
	else if (c ~ /^([Pp]rint|[Tt]ype)$/) {
		n = msgs(1, n, 0)
		for (i = 1; i <= n; i++) { if (i > 1) print ""; show(N[i], c ~ /^[PT]/ ? "all" : "some") }
	} else if (c ~ /^([Rr]e(ply|spond)|[Ff]ollowup)$/) doreply(n, c)
	else if (c == "set") doset(n)
	else if (c == "unset") for (i = 1; i <= n; i++) unset(W[i])
	else if (c == "shell") run(V["SHELL"])
	else if (c == "size") {
		n = msgs(1, n, 0)
		for (i = 1; i <= n; i++) { print N[i] ": " size(N[i]); setdot(N[i], 0) }
	} else if (c == "source") {
		if (!n) return oops("source: no file")
		sourcefile(path(W[1], Q[1]), 0)
	} else if (c == "top") {
		n = msgs(1, n, 0)
		for (i = 1; i <= n; i++) {
			f = lines(N[i], "some", P)
			if (i > 1) print ""
			print "Message " N[i] ":"
			for (k = 1; k <= f && k <= ("toplines" in V ? V["toplines"] : 5); k++) print P[k]
			wasread(N[i])
			setdot(N[i], 1)
		}
	} else if (c == "unalias") for (i = 1; i <= n; i++) delete Alias[W[i]]
}

function names(a,   k) { for (k in a) print k | "sort"; close("sort") }

function dobang(s,   i, c, r) {
	if ("bang" in V) {
		r = ""
		for (i = 1; i <= length(s); i++) {
			c = substr(s, i, 1)
			if (c == "\\" && substr(s, i + 1, 1) == "!") { r = r "!"; i++ }
			else r = r (c == "!" ? lastbang : c)
		}
		s = r
	}
	lastbang = s
	run(s)
}
function dopipe(n,   c, i, k) {
	c = n ? W[n] : val("cmd")
	if (c == "") return oops("pipe: no command, & cmd isn't set")
	if (!(n = msgs(1, n - 1, 0))) return
	c = shcmd(c)
	for (i = 1; i <= n; i++) {
		for (k = A[N[i]]; k <= Z[N[i]]; k++) print L[k] | c
		if ("page" in V) printf "\f" | c
		wasread(N[i])
		setdot(N[i], 1)
	}
	close(c)
}
function doalias(n,   k, i) {
	if (!n) { for (k in Alias) print k " " Alias[k] | "sort"; close("sort"); return }
	if (n == 1) { if (W[1] in Alias) print W[1] " " Alias[W[1]]; else oops(W[1] ": no such alias"); return }
	for (i = 2; i <= n; i++) {
		sub(/,$/, "", W[i])
		# a \ before it is kept, to say it's no alias
		k = (Q[i] ~ /^\\/ ? "\\" : "") W[i]
		if (!index(" " Alias[W[1]] " ", " " k " ")) Alias[W[1]] = Alias[W[1]] (Alias[W[1]] != "" ? " " : "") k
	}
}
# awk has no chdir, so names that aren't from / get the dir before them
function docd(n,   d, c) {
	d = n ? path(W[1], Q[1]) : home "/"
	c = "cd " q(cwd(d)) " && pwd"
	if ((c | getline d) > 0) here = d
	else bad = 1
	close(c)
}
function cwd(f) { return here == "" || f == "" || f ~ /^\// ? f : here "/" f }

function doset(n,   i, k, v, e) {
	if (!n) {
		for (k in V) print k (V[k] != "" ? "=\"" V[k] "\"" : "") | "sort"
		close("sort")
		return
	}
	for (i = 1; i <= n; i++) {
		e = index(W[i], "=")
		k = e ? substr(W[i], 1, e - 1) : W[i]
		v = e ? substr(W[i], e + 1) : ""
		if (k == "") { oops("set: no name"); continue }
		if (!e && k ~ /^no./) { unset(substr(k, 3)); continue }
		if (k == "ask") k = "asksub"
		if (k ~ /^(crt|screen|toplines)$/ && v !~ /^[0-9]*$/) { oops(k ": wants a number"); continue }
		if (k == "screen" && v == "") { delete V[k]; continue }
		V[k] = v
	}
}
function unset(k) {
	if (k == "ask") k = "asksub"
	delete V[k]
	# these have to be something
	if (k == "SHELL") V[k] = "sh"
	if (k == "PAGER") V[k] = "more"
	if (k == "LISTER") V[k] = "ls"
	if (k == "EDITOR") V[k] = "ed"
	if (k == "VISUAL") V[k] = "vi"
	if (k == "MBOX") V[k] = home "/mbox"
	if (k == "DEAD") V[k] = home "/dead.letter"
}

function savemsgs(n, f, how,   i, k, c, l, b, P, m) {
	f = cwd(f)
	c = adder(f)
	l = b = 0
	for (i = 1; i <= n; i++) {
		if (how == "write") { m = lines(N[i], "text", P); for (k = 1; k <= m; k++) { print P[k] | c; b += length(P[k]) + 1 }; l += m }
		else { store(N[i], ST[N[i]] == "read" ? "RO" : "O", c); l += Z[N[i]] - A[N[i]] + 1; b += size(N[i]) }
	}
	if (close(c)) return oops(f ": not written")
	for (i = 1; i <= n; i++) {
		if (how == "copy") wasread(N[i])
		else { SAVED[N[i]]; delete KEEP[N[i]]; delete TOMBOX[N[i]] }
		setdot(N[i], 0)
	}
	print "\"" f "\" " l "/" b
}
function dodelete(n, c,   i, k, last) {
	if (!(n = msgs(1, n, 0))) return
	for (i = 1; i <= n; i++) { DEL[N[i]]; delete KEEP[N[i]] }
	last = N[n]
	for (k = last + 1; k <= nm && k in DEL; k++) ;
	i = k <= nm
	if (!i) for (k = last - 1; k > 0 && k in DEL; k--) ;
	setdot(k, 0)
	seen = 0
	if (c == "delete") { if (k && "autoprint" in V) show(k, "some") }
	else if (i) show(k, "some")
	else print "No more messages"
}
function doundelete(n,   i, k) {
	k = 0
	if (!n) {
		for (i = dot + 1; i <= nm && !k; i++) if (i in DEL) k = i
		for (i = dot; i > 0 && !k; i--) if (i in DEL) k = i
		if (!k) return oops("No applicable messages")
	}
	if (!(n = msgs(1, n, 1, k))) return
	for (i = 1; i <= n; i++) { delete DEL[N[i]]; ST[N[i]] = "read" }
	setdot(N[n], 0)
	if ("autoprint" in V) show(dot, "some")
}
function donext(n,   k) {
	if (n) { if (msgs(1, n, 0)) show(N[1], "some"); return }
	if (dot && !(dot in DEL) && !seen) return show(dot, "some")
	for (k = dot + 1; k <= nm; k++) if (!(k in DEL)) return show(k, "some")
	print "No more messages"
}
function doreply(n, c,   i, to, cc, all, s, m, rec) {
	all = c ~ /^[rf]/
	if ("flipr" in V) all = !all
	if (!(n = msgs(1, n, 0))) return
	if (all) n = 1
	to = cc = ""
	for (i = 1; i <= n; i++) {
		m = field(N[i], "reply-to")
		to = join(to, m != "" ? m : join(field(N[i], "from"), all ? field(N[i], "to") : ""))
		if (all && m == "") cc = join(cc, field(N[i], "cc"))
	}
	m = to
	to = prune(to, "", !("metoo" in V))
	cc = prune(cc, to, !("metoo" in V))
	# it was only to & from us
	if (to == "" && cc == "") to = prune(m, "", 0)
	s = field(N[1], "subject")
	if (tolower(s) !~ /^re: /) s = "Re: " s
	rec = c ~ /ollowup/ ? login(sender(N[1])) : ""
	setdot(N[n], 0)
	newtext(to, cc, s)
	compose(1, rec)
}
function help() {
	print "Commands, each with what's after it in []. A list is numbers, 2-4, . the current, ^ the first, $ the last, * all, + -,"
	print "a name, /text in the subject, or :n new :u unread :r read :o old :d deleted. With no list it's the current message."
	print "p[rint] [list]        show, P with all of the header     d[elete] [list]    delete, dp then shows the next"
	print "n[ext], enter         show the next                      u[ndelete] [list]  take that back"
	print "h[eaders] [message]   list, z+ & z- other screenfuls     f[rom] [list]      list those"
	print "to[p] [list]          the first lines                    si[ze] [list]      how many bytes"
	print "s[ave] [list] file    keep in a file, S by its sender    c[opy] [list] file the same, but not as saved"
	print "w[rite] [list] file   only the text                      pi[pe] [list] cmd  give to a command"
	print "m[ail] address ..     write mail                         r[eply] [message]  to all of them, R only the sender"
	print "fo[llowup] [message]  reply & keep it, F as R            e[dit], v[isual]   look with an editor"
	print "ho[ld] [list]         leave in the mailbox               mb[ox], tou[ch]    move to mbox"
	print "fi[le] [file]         another mailbox: % & # +name       folders            the files there"
	print "a[lias] name addr ..  a name for a few, una[lias]        alt[ernates] name  other names of ours"
	print "di[scard] field ..    don't show it                      ret[ain] field ..  show only those"
	print "se[t] name=value      a variable, uns[et]                so[urce] file      commands from a file"
	print "!command, sh[ell]     run a command                      cd, ec[ho], =, #, l[ist], i[f] s|r el[se] en[dif]"
	print "q[uit]                end                                ex[it], x          end, & change nothing"
}

# runs the commands in file f. In a start-up file one that fails ends it
function sourcefile(f, quiet,   l, n, i, a) {
	n = 0
	f = cwd(f)
	if (f != "/dev/null" && system("[ -r " q(f) " ]")) { if (!quiet) oops(f ": can't read it"); return }
	while ((getline l < f) > 0) {
		if (n && a[n] ~ /(^|[^\\])(\\\\)*\\$/) a[n] = substr(a[n], 1, length(a[n]) - 1) l
		else a[++n] = l
	}
	close(f)
	bad = 0
	for (i = 1; i <= n && !done; i++) {
		if (a[i] ~ /^[ \t]*$/) continue
		docmd(a[i])
		if (bad && quiet) break
	}
	incond = skipping = 0
}

function receive(   f, r, l) {
	f = inbox
	if ("f" in O) f = optind < ARGC ? path(ARGV[optind], ARGV[optind]) : V["MBOX"]
	if ("f" in O && system("[ -r " q(f) " ] && [ ! -d " q(f) " ]")) die(f ": can't read it")
	if (!load(f) && !("f" in O)) { print "No mail for " (user != "" ? user : me); return }
	if ("H" in O) { V["screen"] = nm + 1; headers(1); return }
	if (!("quiet" in V)) print "mailx. ? lists the commands"
	if (!("quiet" in V)) status_()
	if ("header" in V && nm) headers(dot)
	while (!done) {
		r = readln("prompt" in V ? V["prompt"] : "")
		if (r < 0) continue
		if (!r) { if (tty) print ""; done = 1; break }
		l = LN
		while (l ~ /(^|[^\\])(\\\\)*\\$/ && readln("") > 0) l = substr(l, 1, length(l) - 1) LN
		docmd(l)
	}
	if (done == 1 && !finish()) st = 1
}

# Writing mail

function newtext(to, cc, s) {
	To = to; Cc = cc; Bcc = ""; Subject = s
	split("", T)
	nt = 0
}
function addline(l) { T[++nt] = l }

# reads the text & sends it. esc is whether ~ commands work, & rec a file to keep it in for followup
function compose(esc, rec,   r, l, ints, e) {
	if (tty) {
		if ("asksub" in V && Subject == "") { if ((r = readln("Subject: ")) < 0) return abort(1); if (r) Subject = LN }
		if ("askcc" in V) { if ((r = readln("Cc: ", Cc)) < 0) return abort(1); if (r) Cc = unalias(LN) }
		if ("askbcc" in V) { if ((r = readln("Bcc: ", Bcc)) < 0) return abort(1); if (r) Bcc = unalias(LN) }
	}
	ints = ended = 0
	while (1) {
		r = readln("")
		if (r < 0) {
			if ("ignore" in V) { print "@"; continue }
			if (ints++) return abort(1)
			print "(Interrupt: one more & this mail isn't sent)"
			continue
		}
		if (!r) {
			if (tty && "ignoreeof" in V && eofs++ < 100) { print "Use . or ~. to end it"; continue }
			if (tty) print "EOT"
			break
		}
		ints = eofs = 0
		l = LN
		if (l == "." && (tty || !sending) && ("dot" in V || "ignoreeof" in V)) break
		e = "escape" in V ? substr(V["escape"], 1, 1) : "~"
		if (esc && e != "" && substr(l, 1, 1) == e) {
			if (substr(l, 2, 1) == e) { addline(substr(l, 2)); continue }
			escape(substr(l, 2, 1), substr(l, 3))
			if (ended == 1) break
			if (ended) return abort(ended == 2)
			continue
		}
		addline(l)
	}
	send(rec)
}

# the mail isn't sent. keep puts it in the dead letter file
function abort(keep) {
	if (keep && "save" in V) dead()
	if (sending) st = 1
	return 0
}
function dead(   c, i) {
	if (!nt) return
	c = "cat >" q(V["DEAD"])
	for (i = 1; i <= nt; i++) print T[i] | c
	if (!close(c)) print "\"" V["DEAD"] "\" " nt " line" (nt == 1 ? "" : "s") > "/dev/stderr"
}

# the text to a file, & back
function totmp(   i, c) {
	c = "cat >" q(tmpname())
	printf "" | c
	for (i = 1; i <= nt; i++) print T[i] | c
	return close(c)
}
function fromtmp(f,   l) {
	split("", T)
	nt = 0
	while ((getline l < f) > 0) addline(l)
	close(f)
}
# puts message list n, as ~f & ~m do. pre goes before each line that isn't empty
function insert(n, how, pre,   i, k, m, P) {
	for (i = 1; i <= n; i++) {
		m = lines(N[i], how, P)
		for (k = 1; k <= m; k++) addline(P[k] == "" ? "" : pre P[k])
		wasread(N[i])
	}
	print "Inserted " n " message" (n == 1 ? "" : "s")
}
function signature(s,   a, n, i) {
	if (s == "") return
	gsub(/\\t/, "\t", s)
	gsub(/\\n/, "\n", s)
	n = split(s, a, "\n")
	for (i = 1; i <= n; i++) addline(a[i])
}
# one ~ command. Sets ended to 1 for ~., 2 for ~q & 3 for ~x
function escape(c, s,   n, f, i, l, out, k) {
	sub(/^[ \t]+/, "", s)
	if (c == ".") ended = 1
	else if (c == "q") ended = 2
	else if (c == "x") ended = 3
	else if (c == "!") { dobang(s); print "!" }
	else if (c == ":" || c == "_") {
		if (sending) return oops("~" c ": only when reading mail")
		if (s ~ /^[ \t]*(m(a|ai|ail)?|[rRF]|[rR]e.*|fo.*|F.*)([ \t]|$)/) return oops("~" c ": not while writing mail")
		docmd(s)
	} else if (c == "?") {
		print "~. end & send      ~q don't send it    ~x nor keep it     ~p show it"
		print "~s subject         ~t name .. to       ~c name .. cc      ~b name .. bcc     ~h ask for those"
		print "~e, ~v edit        ~r, ~< file read    ~r !cmd its output ~w file write      ~| cmd filter"
		print "~f, ~m [list] add messages, ~m indented, ~F & ~M with all of the header      ~d the dead letter"
		print "~a, ~A sign & Sign ~i variable         ~!cmd run          ~: command         ~~ a line that starts with ~"
	} else if (c == "a" || c == "A") signature(val(c == "a" ? "sign" : "Sign"))
	else if (c == "i") { if (s in V) signature(V[s]) }
	else if (c == "s") Subject = s
	else if (c == "t") To = prune(join(To, unalias(s)), "", 0)
	else if (c == "c") Cc = prune(join(Cc, unalias(s)), "", 0)
	else if (c == "b") Bcc = prune(join(Bcc, unalias(s)), "", 0)
	else if (c == "h") {
		if (!tty) return
		if (readln("To: ", To) > 0) To = unalias(LN)
		if (readln("Subject: ", Subject) > 0) Subject = LN
		if (readln("Cc: ", Cc) > 0) Cc = unalias(LN)
		if (readln("Bcc: ", Bcc) > 0) Bcc = unalias(LN)
	} else if (c == "p") {
		out = pager(nt + 5)
		put("To: " To, out)
		if (Subject != "") put("Subject: " Subject, out)
		if (Cc != "") put("Cc: " Cc, out)
		if (Bcc != "") put("Bcc: " Bcc, out)
		put("", out)
		for (i = 1; i <= nt; i++) put(T[i], out)
		if (out != "") close(out)
	} else if (c == "e" || c == "v") {
		if (totmp()) return nowrite()
		if (!run(V[c == "e" ? "EDITOR" : "VISUAL"] " " q(tmpname()))) fromtmp(tmpname())
		rmtmp()
	} else if (c == "|") {
		if (totmp()) return nowrite()
		i = run("(" s "\n) <" q(tmpname()) " >" q(tmpname() ".o"))
		if (i) oops("exit status " i)
		else fromtmp(tmpname() ".o")
		rmtmp()
	} else if (c == "d" || c == "r" || c == "<") {
		k = nt
		if (c != "d" && s ~ /^!/) {
			out = shcmd(substr(s, 2))
			while ((out | getline l) > 0) addline(l)
			close(out)
		} else {
			if (c == "d") f = V["DEAD"]
			else { if (!words(s)) return oops("no file"); f = cwd(path(W[1], Q[1])) }
			if (system("[ -r " q(f) " ] && [ ! -d " q(f) " ]")) return oops(f ": can't read it")
			while ((getline l < f) > 0) addline(l)
			close(f)
		}
		print nt - k " line" (nt - k == 1 ? "" : "s") " added"
	} else if (c == "w") {
		if (!words(s)) return oops("no file")
		f = cwd(path(W[1], Q[1]))
		out = adder(f)
		printf "" | out
		for (i = 1; i <= nt; i++) print T[i] | out
		if (close(out)) return oops(f ": not written")
		print "\"" f "\" " nt
	} else if (c ~ /[fFmM]/ && c != "") {
		if (sending) return oops("~" c ": only when reading mail")
		if ((n = msgs(1, words(s), 0))) insert(n, c ~ /[FM]/ ? "all" : "some", tolower(c) == "m" ? val("indentprefix") : "")
	} else oops("~" c ": not a command. ~? lists them")
}

# a header field, on more lines when it's long
function fold(name, s,   a, n, i, l) {
	n = split(s, a, /, /)
	l = name ": "
	for (i = 1; i <= n; i++) {
		if (i > 1) l = l ","
		if (i > 1 && length(l) + length(a[i]) > 76) { print l | mailto; l = "" }
		l = l (i > 1 ? " " : "") a[i]
	}
	print l | mailto
}
# the message as a mailbox has it, to file f. 0 when it can't be written
function deliver(f,   i, high) {
	mailto = adder(f)
	print "From " me " " fromdate | mailto
	print "Date: " date | mailto
	print "From: " me | mailto
	if (To != "") fold("To", To)
	if (Cc != "") fold("Cc", Cc)
	if (Subject != "") print "Subject: " Subject | mailto
	print "Message-ID: <" msgid "@" node ">" | mailto
	for (i = 1; i <= nt && !high; i++) high = T[i] ~ /[\200-\377]/
	if (high) print "MIME-Version: 1.0\nContent-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: 8bit" | mailto
	print "" | mailto
	for (i = 1; i <= nt; i++) print (T[i] ~ /^From / ? ">" : "") T[i] | mailto
	print "" | mailto
	return !close(mailto)
}
function send(rec,   a, n, i, c, ok, all, f) {
	if (!nt && "E" in O) return 1
	To = prune(To, "", 0)
	all = join(join(To, Cc), Bcc)
	n = addrs(all, a)
	ok = n > 0
	if (!n) oops("mailx: no address")
	for (i = 1; i <= n; i++) if (!islocal(a[i])) { oops("mailx: " a[i] ": no such user here, & mail can't leave waxos"); ok = 0 }
	if (ok) {
		if (Subject ~ /\n/) gsub(/\n/, " ", Subject)
		c = "date -u '+%a, %d %b %Y %H:%M:%S +0000|%a %b %e %H:%M:%S %Y|%Y%m%d%H%M%S'; echo $$"
		c | getline f
		split(f, a, "|")
		date = a[1]; fromdate = a[2]
		c | getline f
		close(c)
		msgid = a[3] "." f "." ++sent
		# islocal only asks for it when an address has a @
		if (node == "") islocal("x@x")
		# all of them are us, so it's put there once
		if (!deliver(inbox)) { oops("mailx: can't write " inbox); ok = 0 }
	}
	if (!ok) { if ("save" in V) dead(); st = 1; return 0 }
	addrs(To, a)
	f = rec != "" ? recfile(rec) : "F" in O ? recfile(login(a[1])) : val("record") != "" ? recfile(V["record"]) : ""
	if (f != "" && !deliver(cwd(f))) { oops("mailx: can't write " f); st = 1 }
	return 1
}
