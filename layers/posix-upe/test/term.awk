# Types a test's keys at a terminal & checks the screen they make. See term, which runs this.
# Input: what the terminal was sent, with \001 put in every 50 ms. Vars: cases, name, keys (the file to type to), R, C, first
BEGIN {
	RS = "\001"
	FS = "\t"
	ORS = ""
	P = "\\$ ?$"
	for (r = R - 1; r > 0; r--) S[r] = ""
	S[0] = ""
	c = 0
	step("", P)
	if (first != "") step(first "\\r", "\\n" P)
	oldrs = RS
	RS = "\n"
	while ((getline l < cases) > 0) {
		if (l ~ /^#/ || l == "") continue
		if (l ~ /^== /) { on = substr(l, 4) == name; continue }
		if (!on) continue
		i = index(l, "\t")
		w = substr(l, i)
		sub(/^\t+/, "", w)
		step(substr(l, 1, i - 1), w)
	}
	RS = oldrs
	if (steps < 3 && first != "" || steps < 2) { print "no test " name "\n"; bad = 1; exit }
	at = 1
	type("")
}
function step(k, w) {
	gsub(/@P/, "\\$ ?$", w)
	K[++steps] = k
	W[steps] = w
}
# \r \e \t \\ & \cX, a control key
function type(s,   o, i, c) {
	o = ""
	while ((i = index(s, "\\")) > 0) {
		o = o substr(s, 1, i - 1)
		c = substr(s, i + 1, 1)
		s = substr(s, i + 2)
		if (c == "r") o = o "\r"
		else if (c == "e") o = o "\033"
		else if (c == "t") o = o "\t"
		else if (c == "c") {
			o = o sprintf("%c", substr(s, 1, 1) == "?" ? 127 : index("ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_", substr(s, 1, 1)))
			s = substr(s, 2)
		} else o = o c
	}
	print o s > keys
	fflush(keys)
}
function pad(s, n) { while (length(s) < n) s = s " "; return s }
function down(   i) {
	if (r < R - 1) { r++; return }
	for (i = 0; i < R - 1; i++) S[i] = S[i + 1]
	S[R - 1] = ""
}
function put(s) {
	while (s != "") {
		if (c >= C) { c = 0; down() }
		k = C - c
		if (k > length(s)) k = length(s)
		S[r] = substr(pad(S[r], c), 1, c) substr(s, 1, k) substr(S[r], c + k + 1)
		c += k
		s = substr(s, k + 1)
	}
}
function esc(a, n,   v, k, i) {
	split(a, v, ";")
	k = v[1] > 0 ? v[1] + 0 : 1
	if (n == "H") { r = (k > R ? R : k) - 1; c = v[2] > 0 ? v[2] - 1 : 0; if (c >= C) c = C - 1 }
	else if (n == "K") S[r] = substr(S[r], 1, c)
	else if (n == "J") {
		if (a == "2") for (i = 0; i < R; i++) S[i] = ""
		else { S[r] = substr(S[r], 1, c); for (i = r + 1; i < R; i++) S[i] = "" }
	} else if (n == "g") { if (a == "3") { split("", stop); set = 1 } }
	else if (n == "n") type("\\e[" (r + 1) ";" (c < C ? c + 1 : C) "R")
}
function feed(t,   x) {
	t = rest t
	rest = ""
	while (t != "") {
		if (match(t, /^[^\001-\037]+/)) { x = substr(t, 1, RLENGTH); t = substr(t, RLENGTH + 1); put(x); continue }
		x = substr(t, 1, 1)
		if (x == "\033") {
			if (match(t, /^\033\[[?0-9;]*[@-~]/)) esc(substr(t, 3, RLENGTH - 3), substr(t, RLENGTH, 1))
			else if (t ~ /^\0337/) { sr = r; sc = c; RLENGTH = 2 }
			else if (t ~ /^\0338/) { r = sr; c = sc; RLENGTH = 2 }
			else if (t ~ /^\033H/) { stop[c]; set = 1; RLENGTH = 2 }
			else if (length(t) < 12) { rest = t; return }
			else RLENGTH = 1
			t = substr(t, RLENGTH + 1)
			continue
		}
		t = substr(t, 2)
		if (x == "\r") c = 0
		else if (x == "\n") down()
		else if (x == "\b") { if (c >= C) c = C - 1; if (c > 0) c-- }
		else if (x == "\t") { do c++; while (c < C && (set ? !(c in stop) : c % 8)); if (c >= C) c = C - 1 }
	}
}
# the screen, without blanks at the ends of lines, or empty lines at its end. A test for <row,col> has the cursor after it
function screen(   i, s, l) {
	s = ""
	for (i = 0; i < R; i++) { l = S[i]; sub(/ +$/, "", l); s = s l "\n" }
	sub(/\n+$/, "", s)
	return s
}
{
	feed($0)
	s = screen()
	if (W[at] ~ />\$$/) s = s "\n<" r "," c ">"
	ticks++
	# it has to stay so for a moment
	if (s ~ W[at]) {
		if (++same < 3) next
		same = ticks = 0
		if (++at > steps) exit
		type(K[at])
	} else {
		same = 0
		if (ticks > 300) {
			gsub(/\n/, "\n  |", s)
			print "FAIL " name ": after " K[at] " wanted " W[at] ", got <" r "," c ">\n  |" s "\n"
			bad = 1
			exit
		}
	}
}
END { exit bad || at <= steps }
