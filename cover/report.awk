# awk -v html=FILE -f report.awk OPS LINES -      with the marks on stdin, as od's numbers. From the dir the source is in
# LINES is what wa writes with the marks, see covsay in boot/wa.w0. All runs' marks are one after another, 128 KiB each
# OPS is the ops.wa of k1's CPU: k0 puts machine code in place of the funcs it has, so those have no marks & are left out
BEGIN { SIZE = 131072 }
FILENAME == "-" {
	for (i = 1; i <= NF; i++) if ($i) seen[(at + i - 1) % SIZE] = 1
	at += NF
	next
}
FILENAME ~ /ops\.wa$/ { if ($1 == "export") machine[$2] = 1; next }
$1 == "F" { skip = $4 in machine }
skip { next }
{ kind[++n] = $1; mark[n] = $2; place[n] = $3; what[n] = $4 }

function note(s) { notes[p] = notes[p] (notes[p] == "" ? "" : ", ") s }
function way(m) {
	ways[f]++
	if (m in seen) { wayseen[f]++; return 1 }
	gap[p] = 1
	return 0
}
# the S at i, & the Cs after it. Values no case has are the default's
function sw(i,  j, m, end, other, miss) {
	split("", cased)
	m = mark[i]
	end = m + what[i]
	for (j = i + 1; kind[j] == "C"; j++) {
		cased[mark[j]] = 1
		if (!way(mark[j])) miss = miss " " what[j]
	}
	if (miss != "") note("never" (miss ~ / .* / ? " any of" : "") miss)
	for (; m <= end; m++) if (!(m in cased) && m in seen) other = m
	if (!way(other == "" ? end : other)) note("never another value")
}
function esc(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); return s }
function percent(a, b) { return b ? sprintf("%.1f%%", int(a * 1000 / b) / 10) : "-" }
function cell(a, b) {
	if (!b) return "<td>"
	return "<td>" percent(a, b) " <meter value=" a " max=" b "></meter> <small>" a " of " b "</small>"
}
function row(name, f) {
	return "<tr><th>" name cell(ran[f] + 0, ops[f]) cell(wayseen[f] + 0, ways[f]) cell(called[f] + 0, funcs[f])
}

END {
	if (!at || at % SIZE) { print "report.awk: a k1 didn't write all its marks" >"/dev/stderr"; exit 1 }
	for (i = 1; i <= n; i++) {
		p = f = place[i]
		sub(/:[0-9]*$/, "", f)
		if (!(f in known)) { known[f] = 1; files[++nf] = f }
		yes = mark[i] in seen
		if (kind[i] == "O") {
			ops[f]++
			all[p]++
			if (yes) { ran[f]++; some[p]++ }
		} else if (kind[i] == "F") {
			funcs[f]++
			if (yes) called[f]++; else note("never called")
		# a branch that wasn't reached is already said by its line
		} else if (kind[i] == "B") {
			a = way(mark[i])
			b = way(mark[i] + 1)
			if (a != b) note(what[i] (a ? " never 0" : " always 0"))
		} else if (kind[i] == "S") sw(i)
	}
	for (i = 2; i <= nf; i++) {
		f = files[i]
		for (j = i; j > 1 && files[j - 1] > f; j--) files[j] = files[j - 1]
		files[j] = f
	}
	for (i = 1; i <= nf; i++) {
		f = files[i]
		ops[""] += ops[f]; ran[""] += ran[f]
		ways[""] += ways[f]; wayseen[""] += wayseen[f]
		funcs[""] += funcs[f]; called[""] += called[f]
	}

	print "<!DOCTYPE html><html lang=en><meta charset=utf-8><meta name=viewport content=\"width=device-width\"><title>k1's coverage</title><style>" >html
	print ":root{color-scheme:light dark}body{font:15px sans-serif;margin:1.5em}table{border-spacing:1em .2em}th{text-align:left}thead th{font-weight:normal}td{white-space:nowrap}" >html
	print "small{opacity:.7}summary{cursor:pointer;font-weight:bold;padding:.4em 0}pre{margin:0;overflow-x:auto;tab-size:4;font:13px/1.45 monospace}" >html
	print "pre div{white-space:pre;width:max-content;min-width:100%}i{font-style:normal;opacity:.75;margin-left:3em}b{display:inline-block;width:6em;font-weight:normal;opacity:.7;user-select:none}" >html
	print ".y{background:light-dark(#e3f5e3,#12301a)}.n{background:light-dark(#fbdcdc,#4a1a1c)}.s{background:light-dark(#fdf0c4,#40350f)}" >html
	print "#gaps:checked~details .y,#gaps:checked~details .o{display:none}</style>" >html
	print "<h1>k1's coverage</h1><p><span class=y>+ all of it ran</span> <span class=s>~ some did, or a branch only went one way</span> <span class=n>- none did</span>" >html
	print "<table><thead><tr><th><th>instructions<th>ways of branches<th>funcs<tbody>" >html
	print row("all", "") >html
	for (i = 1; i <= nf; i++) print row("<a href=\"#" files[i] "\">" files[i] "</a>", files[i]) >html
	print "</table><input type=checkbox id=gaps><label for=gaps> only lines that lack something</label>" >html
	for (i = 1; i <= nf; i++) {
		f = files[i]
		print "<details id=\"" f "\"><summary>" f " " percent(ran[f] + 0, ops[f]) "</summary><pre>" >html
		for (k = 1; (getline s <f) > 0; k++) {
			p = f ":" k
			c = "o"; sign = " "
			if (all[p] && !some[p]) { c = "n"; sign = "-" }
			else if (some[p] < all[p] || p in notes || p in gap) { c = "s"; sign = "~" }
			else if (all[p]) { c = "y"; sign = "+" }
			if (c == "s" && !all[p]) { c = "n"; sign = "-" }
			if (c == "s" && some[p] < all[p]) notes[p] = some[p] " of " all[p] " ran" (p in notes ? ", " notes[p] : "")
			# print each line in one go, with no blank lines between
			printf "<div class=%s><b>%5d %s</b>%s%s</div>", c, k, sign, esc(s), (p in notes ? "<i># " esc(notes[p]) "</i>" : "") >html
		}
		close(f)
		print "</pre></details>" >html
	}
	# a link opens its file
	print "<script>onhashchange=()=>{let d=document.getElementById(decodeURIComponent(location.hash.slice(1)));if(d){d.open=true;d.scrollIntoView()}};onhashchange()</script>" >html

	printf "%-24s %12s %6s %6s\n", "", "instructions", "ways", "funcs"
	for (i = 1; i <= nf + 1; i++) {
		f = i > nf ? "" : files[i]
		printf "%-24s %12s %6s %6s\n", (f == "" ? "all" : f), percent(ran[f] + 0, ops[f]), percent(wayseen[f] + 0, ways[f]), percent(called[f] + 0, funcs[f])
	}
}
