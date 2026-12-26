# awk -v html=FILE -f report.awk CPU ..      from the dir the source is in, for the CPUs that have marks in out/cover/CPU/
# lines & compiler there are what wa writes with the marks of main/ & compiler/, see covsay in boot/wa.w0. marks has all runs' one after another, 128 KiB each
# The compiler's start at COMPCOVER of those, see kernel/compiler.wa
# What k1, its compiler & other CPUs' k1s have in the same func, line & place counts once, & ran if it did in any of them
# ops.wa is for what k1 has as machine code: k0 puts that in place of the funcs, so those have no marks & are left out
BEGIN {
	SIZE = 131072; COMPCOVER = 65536; COMPMARKS = 16384
	marks = 0
	for (a = 1; a < ARGC && !failed; a++) {
		cpu = ARGV[a]
		dir = "out/cover/" cpu "/"
		split("", raw)
		split("", machine)
		at = 0
		od = "od -An -v -tu1 " dir "marks"
		while ((od | getline) > 0) {
			for (i = 1; i <= NF; i++) if ($i) raw[(at + i - 1) % SIZE] = 1
			at += NF
		}
		close(od)
		if (!at || at % SIZE) stop("a k1 on " cpu " didn't write all its marks")
		while ((getline <("kernel/" cpu "/ops.wa")) > 0) if ($1 == "export") machine[$2] = 1
		lines(dir "lines", 0, COMPCOVER)
		lines(dir "compiler", COMPCOVER, COMPCOVER + COMPMARKS)
	}
	exit
}
function stop(s) { print "report.awk: " s >"/dev/stderr"; failed = 1; exit 1 }
# base: where its marks start, & end is where their room does
function lines(file, base, end,  m, fn, skip, key, i, id, sw_, swraw) {
	while ((getline <file) > 0) {
		m = $2 + base
		if (m >= end) stop("too many marks for their room in k1")
		if ($1 == "F") {
			# only k1 has machine code
			skip = !base && $4 in machine
			fn = $3 " " $4
			split("", nth)
		}
		if (skip) continue
		if ($1 == "C") key = "C " sw_ " " m - swraw
		else { key = fn " " $1 " " $3 " " ($1 == "O" ? "" : $4); key = key " " ++nth[key] }
		if (!(key in ids)) {
			ids[key] = ++n
			kind[n] = $1; place[n] = $3; what[n] = $4
			if ($1 == "C") mark[n] = mark[sw_] + m - swraw
			else { mark[n] = marks; marks += $1 == "B" ? 2 : $1 == "S" ? $4 + 1 : 1 }
		}
		id = ids[key]
		if ($1 == "S") { sw_ = id; swraw = m }
		if ($1 == "C") continue
		for (i = $1 == "B" ? 1 : $1 == "S" ? $4 : 0; i >= 0; i--) if ((m + i) in raw) seen[mark[id] + i] = 1
	}
	close(file)
}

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
	if (failed) exit 1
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

	printf "%-26s %12s %6s %6s\n", "", "instructions", "ways", "funcs"
	for (i = 1; i <= nf + 1; i++) {
		f = i > nf ? "" : files[i]
		printf "%-26s %12s %6s %6s\n", (f == "" ? "all" : f), percent(ran[f] + 0, ops[f]), percent(wayseen[f] + 0, ways[f]), percent(called[f] + 0, funcs[f])
	}
}
