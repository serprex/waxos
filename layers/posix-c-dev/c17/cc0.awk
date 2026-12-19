# cc0: compiles a part of C to flat wat, for layers/base/boot's wat. It's only meant to build the first c17, which then
# builds itself. All files are compiled as one program, & only what _start needs is written.
#   LC_ALL=C awk -f cc0.awk INCLUDEDIR FILE.c .. >OUT.wat
# Left out: bit-fields, variable length arrays, setjmp, _Generic, functions with no prototype, #if (but #ifdef is in),
# & goto but to a label further down in the function's own block. There are few checks, as c17 does them all.
#
# A type is text: v void, b bool, c C char, s S short, i u int, l L long long, f float, d double (the capital & u
# are unsigned), pT pointer to T, aN:T array, t5; struct or union, F5; function. Enums & long are int.
# A float is kept as f64, rounded whenever it's made.
# An expression is a number e. ET is its type, & EK its kind:
#   c  a number, EV       v  a value, which code EC leaves on the stack
#   a  an address, code EC plus EO      m  what's in memory there      r  a local, number EO
# ED is shorter code for when the value isn't used

function die(m) {
	print "cc0: " FILE[XF[P]] ":" XL[P] ": " m " at '" X[P] "'" >"/dev/stderr"
	failed = 1
	exit 1
}

# ---- the preprocessor

# Splits line s to tokens T, TK (i n s c p) from tn on
function split1(s, q) {
	while (1) {
		sub(/^[ \t\r\f]+/, "", s)
		if (s == "") return
		if (match(s, /^[A-Za-z_][A-Za-z_0-9]*/)) {
			q = "i"
			# L"text"
			if (RLENGTH == 1 && s ~ /^L["']/) {
				T[tn] = "L"; TK[tn++] = "L"
				s = substr(s, 2)
				continue
			}
		} else if (match(s, /^[.]?[0-9]([eEpP][+-]|[A-Za-z_0-9.])*/)) q = "n"
		else if (match(s, /^"([^"\\]|\\.)*"/)) q = "s"
		else if (match(s, /^'([^'\\]|\\.)*'/)) q = "c"
		else {
			q = "p"
			RLENGTH = 1
			if (substr(s, 1, 3) in PUN) RLENGTH = 3
			else if (substr(s, 1, 2) in PUN) RLENGTH = 2
		}
		T[tn] = substr(s, 1, RLENGTH)
		TK[tn++] = q
		s = substr(s, RLENGTH + 1)
	}
}

function push(t, k, h) { S[sp] = t; SK[sp] = k; SH[sp++] = h }

# Expands what's on the stack above base, adding it to the output X, XK
function expand(base, t, k, h, m, i, j, n, d, np, an, a, ak, ea, eak, en, b, bk, bn, x, done, from) {
	while (sp > base) {
		t = S[--sp]; k = SK[sp]; h = SH[sp]
		if (k != "i" || !(t in MB) || index(h, " " t " ")) {
			X[xn] = t; XK[xn] = k; XL[xn] = line; XF[xn++] = file
			continue
		}
		np = MP[t]
		n = MB[t]
		if (np < 0) {
			h = h " " t " "
			for (i = n - 1; i >= 0; i--) push(MT[t, i], MK[t, i], h)
			continue
		}
		if (sp <= base || S[sp - 1] != "(") {
			X[xn] = t; XK[xn] = k; XL[xn] = line; XF[xn++] = file
			continue
		}
		# the args
		sp--
		d = 0; i = 0; an[0] = 0
		while (1) {
			if (sp <= base) { P = 0; X[0] = t; die("this macro call has no end") }
			m = S[--sp]
			if (SK[sp] == "p") {
				if (m == "(") d++
				else if (m == ")" && d-- == 0) break
				else if (m == "," && d == 0 && i < np - 1) { an[++i] = 0; continue }
			}
			a[i, an[i]] = m
			ak[i, an[i]++] = SK[sp]
		}
		h = h " " t " "
		# the body with args put in, to b
		bn = 0
		split("", done)
		for (i = 0; i < n; i++) {
			m = MT[t, i]; k = MK[t, i]
			if (m == "#" && k == "p") {
				j = MA[t, ++i]
				x = ""
				for (d = 0; d < an[j]; d++) x = x a[j, d]
				gsub(/[\\"]/, "\\\\&", x)
				b[bn] = "\"" x "\""; bk[bn++] = "s"
				continue
			}
			if (m == "##" && k == "p") {
				i++
				if ((t, i) in MA) {
					j = MA[t, i]
					if (an[j]) b[bn - 1] = b[bn - 1] a[j, 0]
					for (d = 1; d < an[j]; d++) { b[bn] = a[j, d]; bk[bn++] = ak[j, d] }
				} else b[bn - 1] = b[bn - 1] MT[t, i]
				continue
			}
			if (!((t, i) in MA)) { b[bn] = m; bk[bn++] = k; continue }
			j = MA[t, i]
			if (MT[t, i + 1] == "##") {
				for (d = 0; d < an[j]; d++) { b[bn] = a[j, d]; bk[bn++] = ak[j, d] }
				continue
			}
			if (!(j in done)) {
				done[j] = 1
				from = xn
				x = sp
				for (d = an[j] - 1; d >= 0; d--) push(a[j, d], ak[j, d], h)
				expand(x)
				en[j] = xn - from
				for (d = 0; d < en[j]; d++) { ea[j, d] = X[from + d]; eak[j, d] = XK[from + d] }
				xn = from
			}
			for (d = 0; d < en[j]; d++) { b[bn] = ea[j, d]; bk[bn++] = eak[j, d] }
		}
		for (i = bn - 1; i >= 0; i--) push(b[i], bk[i], h)
	}
}

# Expands the tokens read so far
function flush1(i) {
	for (i = tn - 1; i >= 0; i--) push(T[i], TK[i], "")
	tn = 0
	expand(0)
}

function define(s, n, i, j, np, par) {
	match(s, /^[ \t]*[A-Za-z_][A-Za-z_0-9]*/)
	n = substr(s, 1, RLENGTH)
	sub(/^[ \t]*/, "", n)
	s = substr(s, RLENGTH + 1)
	np = -1
	if (s ~ /^\(/) {
		i = index(s, ")")
		j = substr(s, 2, i - 2)
		gsub(/[ \t]/, "", j)
		np = split(j, par, ",")
		s = substr(s, i + 1)
	}
	undef(n)
	split1(s)
	MP[n] = np
	MB[n] = tn
	for (i = 0; i < tn; i++) {
		MT[n, i] = T[i]
		MK[n, i] = TK[i]
		for (j = 1; j <= np; j++) if (T[i] == par[j] || (par[j] == "..." && T[i] == "__VA_ARGS__")) MA[n, i] = j - 1
	}
	tn = 0
}
function undef(n, i) {
	if (!(n in MB)) return
	for (i = 0; i <= MB[n]; i++) { delete MT[n, i]; delete MA[n, i] }
	delete MB[n]
}

function readfile(path, l, l2, n, was, skip, conds, w, comment, a, r) {
	was = file
	FILE[file = ++nfile] = path
	n = skip = conds = 0
	while ((r = (getline l < path)) > 0) {
		n++
		while (l ~ /\\$/ && (getline l2 < path) > 0) { l = substr(l, 1, length(l) - 1) l2; n++ }
		if (index(l, "/") || comment) {
			if (comment) {
				if (!(a = index(l, "*/"))) continue
				l = substr(l, a + 2)
				comment = 0
			}
			# skip over strings to find a comment
			l2 = ""
			while (match(l, /"([^"\\]|\\.)*"|'([^'\\]|\\.)*'|\/\/|\/\*/)) {
				w = substr(l, RSTART, 2)
				if (w == "//") { l = substr(l, 1, RSTART - 1); break }
				if (w == "/*") {
					l2 = l2 substr(l, 1, RSTART - 1) " "
					l = substr(l, RSTART + 2)
					if (!(a = index(l, "*/"))) { comment = 1; l = ""; break }
					l = substr(l, a + 2)
				} else {
					l2 = l2 substr(l, 1, RSTART + RLENGTH - 1)
					l = substr(l, RSTART + RLENGTH)
				}
			}
			l = l2 l
		}
		if (l !~ /^[ \t]*#/) {
			if (!skip) {
				line = n
				split1(l)
				# a macro call doesn't go on past these
				if (l ~ /[;}]$/) flush1()
			}
			continue
		}
		sub(/^[ \t]*#[ \t]*/, "", l)
		match(l, /^[a-z]*/)
		w = substr(l, 1, RLENGTH)
		l = substr(l, RLENGTH + 1)
		if (w == "ifdef" || w == "ifndef") {
			gsub(/[ \t]/, "", l)
			if (skip) skip++
			else if ((l in MB) != (w == "ifdef")) skip = 1
		} else if (w == "else") { if (skip < 2) skip = !skip }
		else if (w == "endif") { if (skip) skip-- }
		else if (!skip) {
			flush1()
			if (w == "define") define(l)
			else if (w == "undef") { gsub(/[ \t]/, "", l); undef(l) }
			else if (w == "include") {
				a = l
				gsub(/^[ \t]*["<]|[">][ \t]*$/, "", a)
				if (l ~ /"/) {
					l2 = path
					sub(/[^\/]*$/, "", l2)
					a = l2 a
				} else a = incdir "/" a
				readfile(a)
			} else { P = 0; XF[0] = file; XL[0] = n; die("#" w " isn't known") }
		}
	}
	if (r < 0) { P = 0; XF[0] = file; die("can't read this file") }
	close(path)
	flush1()
	file = was
}

# ---- types

function elem(t) {
	if (t ~ /^a/) return substr(t, index(t, ":") + 1)
	return substr(t, 2)
}
function len(t) { return substr(t, 2, index(t, ":") - 2) }
function id(t) { return substr(t, 2) + 0 }
function size(t, c) {
	if (t in SZ) return SZ[t]
	c = substr(t, 1, 1)
	if (c == "a") {
		if (len(t) == "") die("this array has no size yet")
		return SZ[t] = len(t) * size(elem(t))
	}
	if (c == "p") return SZ[t] = 4
	if (c == "t") {
		if (!(id(t) in SS)) die("this struct isn't complete")
		return SZ[t] = SS[id(t)]
	}
	if (c == "F" || c == "v") return 1
	die("no size for " t)
}
function align(t, c) {
	c = substr(t, 1, 1)
	if (c == "a") return align(elem(t))
	if (c == "t") return SA[id(t)]
	return size(t)
}
function uns(t) { return index("bCSuLp", substr(t, 1, 1)) }
# its type in wasm
function wt(t, c) {
	c = substr(t, 1, 1)
	return c == "l" || c == "L" ? "i64" : c == "f" || c == "d" ? "f64" : "i32"
}
function isint(t) { return index("bcCsSiulL", substr(t, 1, 1)) }
function isflo(t) { return t == "f" || t == "d" }
function isagg(t) { return t ~ /^t/ }
function promote(t) { return index("bcCsS", substr(t, 1, 1)) ? "i" : t }
function common(a, b) {
	if (a == "d" || b == "d") return "d"
	if (a == "f" || b == "f") return "f"
	if (a == "L" || b == "L") return "L"
	if (a == "l" || b == "l") return "l"
	return a == "u" || b == "u" ? "u" : "i"
}

# ---- numbers

function i2s(v) { return sprintf("%.0f", v) }
function floor(v, i) { i = int(v); return i > v ? i - 1 : i }
# v as an int type t holds it
function norm(t, v, m) {
	if (t == "b") return v != 0
	if (t == "l" || t == "L") return v
	m = t == "c" || t == "C" ? 256 : t == "s" || t == "S" ? 65536 : 4294967296
	v -= floor(v / m) * m
	if (!uns(t) && v >= m / 2) v -= m
	return v
}
function bitop(o, a, b, r, m, i, x, y) {
	a = norm("u", a); b = norm("u", b)
	m = 1
	for (i = 0; i < 32; i++) {
		x = a % 2; y = b % 2
		if (o == "&" ? x && y : o == "|" ? x || y : x != y) r += m
		a = (a - x) / 2; b = (b - y) / 2
		m *= 2
	}
	return r + 0
}
function k64(hi, lo) {
	if (hi == 0 && lo < 2147483648) return "i64.const " i2s(lo) " "
	return "i64.const " i2s(norm("i", hi)) " i64.const 32 i64.shl i32.const " i2s(lo) " i64.extend_i32_u i64.or "
}
# Puts the bits of double v in HI & LO
function bits(v, s, e, m) {
	HI = LO = 0
	if (v == 0) return
	if (v < 0) { s = 2147483648; v = -v }
	e = 1023
	while (v >= 4294967296) { v /= 4294967296; e += 32 }
	while (v >= 2) { v /= 2; e++ }
	while (v < 1 / 4294967296 && e > 33) { v *= 4294967296; e -= 32 }
	while (v < 1 && e > 1) { v *= 2; e-- }
	if (v < 1) e = 0; else v -= 1
	v *= 1048576
	HI = int(v)
	LO = (v - HI) * 4294967296
	HI += s + e * 1048576
}
# Code for the number v of type t
function kcode(t, v, w) {
	w = wt(t)
	if (w == "i32") return "i32.const " i2s(norm("i", v)) " "
	if (w == "i64") {
		if (v < 2147483648 && v >= -2147483648) return "i64.const " i2s(v) " "
		return k64(floor(v / 4294967296), v - floor(v / 4294967296) * 4294967296)
	}
	if (v == int(v) && v < 2147483648 && v > -2147483648) return "i32.const " i2s(v) " f64.convert_i32_s "
	bits(v)
	return k64(HI, LO) "f64.reinterpret_i64 "
}

# ---- expressions

function ex(k, t, c, o) { EK[++en] = k; ET[en] = t; EC[en] = c; EO[en] = o; delete ED[en]; return en }
function kon(t, v) { EK[++en] = "c"; ET[en] = t; EV[en] = v; delete ED[en]; return en }

function addr(e) { return EO[e] ? EC[e] "i32.const " EO[e] " i32.add " : EC[e] }
function memarg(o) { return o ? " offset=" o " " : " " }
function where(e) { return EO[e] < 0 ? addr(e) : EC[e] }
function offs(e) { return EO[e] < 0 ? 0 : EO[e] }
function load(t, o, c) {
	c = substr(t, 1, 1)
	o = memarg(o)
	if (c == "f") return "f32.load" o "f64.promote_f32 "
	return LD[c] o
}
function store(t, o, c) {
	c = substr(t, 1, 1)
	o = memarg(o)
	if (c == "f") return "f32.demote_f64 f32.store" o
	return ST[c] o
}

# Arrays & functions become addresses
function rval(e, t) {
	t = ET[e]
	if (t ~ /^a/) return ex("a", "p" elem(t), EC[e], EO[e])
	if (t ~ /^F/) return ex("a", "p" t, EC[e], EO[e])
	return e
}
# Code that puts e's value on the stack
function val(e, k, t) {
	t = ET[e]
	if (t ~ /^[aF]/ || isagg(t)) return addr(e)
	k = EK[e]
	if (k == "c") return kcode(t, EV[e])
	if (k == "v") return EC[e]
	if (k == "a") return addr(e)
	if (k == "r") return "local.get " EO[e] " "
	return where(e) load(t, offs(e))
}
function drop(e) {
	if (e in ED) return ED[e]
	if (EK[e] == "c" || EK[e] == "r") return ""
	if (EK[e] == "v" && ET[e] == "v") return EC[e]
	if (EC[e] ~ /^(local|global)\.get [^ ]+ $/) return ""
	return EC[e] "drop "
}
# Code for an i32 that's 0 when e is
function truth(e, w) {
	w = wt(ET[e])
	return val(e) (w == "i32" ? "" : w == "i64" ? "i64.const 0 i64.ne " : "i32.const 0 f64.convert_i32_s f64.ne ")
}

function conv(e, t, f, c, w, fw) {
	e = rval(e)
	f = ET[e]
	if (f == t || t == "v" || isagg(t)) return e
	if (f == "v") die("void has no value")
	if (EK[e] == "c") {
		if (isflo(t)) {
			if (t == "d" || EV[e] == int(EV[e]) && EV[e] < 16777216 && EV[e] > -16777216) return kon(t, EV[e])
		} else if (t != "L" || EV[e] >= 0) return kon(t, norm(t, isflo(f) ? int(EV[e]) : EV[e]))
	}
	if (t ~ /^p/ && f ~ /^p/) { EK[++en] = EK[e]; EC[en] = EC[e]; EO[en] = EO[e]; ET[en] = t
		if (EK[e] == "m") { EK[en] = "v"; EC[en] = val(e) }
		delete ED[en]
		return en
	}
	if (t == "b") return ex("v", t, f == "b" ? val(e) : truth(e) (wt(f) == "i32" ? "i32.const 0 i32.ne " : ""))
	c = val(e)
	w = wt(t); fw = wt(f)
	if (w == "f64") {
		if (fw != "f64") c = c "f64.convert_" fw (uns(f) ? "_u " : "_s ")
		if (t == "f") c = c "f32.demote_f64 f64.promote_f32 "
		return ex("v", t, c)
	}
	if (w == "i64") return ex("v", t, fw == "i64" ? c : fw == "f64" ? c "i64.trunc_f64" (uns(t) ? "_u " : "_s ") : c "i64.extend_i32" (uns(f) ? "_u " : "_s "))
	if (fw == "i64") c = c "i32.wrap_i64 "
	if (fw == "f64") c = c "i32.trunc_f64" (t == "u" ? "_u " : "_s ")
	return ex("v", t, c narrow(f, t))
}
# Code that cuts an i32 from type f to t
function narrow(f, t, n) {
	n = index("cCsS", t)
	if (!n || (index("cCsS", f) && (t == f || (n > 2 && size(f) == 1 && (t == "s" || uns(f)))))) return ""
	if (f == "b") return ""
	if (n == 2) return "i32.const 255 i32.and "
	if (n == 4) return "i32.const 65535 i32.and "
	n = n == 1 ? 24 : 16
	return "i32.const " n " i32.shl i32.const " n " i32.shr_s "
}

# A local for use until the end of the statement
function tmp(w, l) {
	l = newloc(w)
	TU[ntu++] = l
	return l
}
function newloc(w) {
	if (NFR[w]) return FRL[w, --NFR[w]]
	LOC[nloc] = w
	return nloc++
}
function freeloc(l) { FRL[LOC[l], NFR[LOC[l]]++] = l }
function endtmp() { while (ntu) freeloc(TU[--ntu]) }

function frame(n, at) {
	framecur = floor((framecur + 7) / 8) * 8
	at = framecur
	framecur += n
	if (framecur > framemax) framemax = framecur
	return at
}

# Code for a op b, both of type t & on the stack
function arith(o, t, w, u) {
	w = wt(t)
	u = w == "f64" ? "" : uns(t) ? "_u" : "_s"
	if (o == "+") o = "add"
	else if (o == "-") o = "sub"
	else if (o == "*") o = "mul"
	else if (o == "/") o = "div" u
	else if (o == "%") o = "rem" u
	else if (o == "&") o = "and"
	else if (o == "|") o = "or"
	else if (o == "^") o = "xor"
	else if (o == "<<") o = "shl"
	else if (o == ">>") o = "shr" u
	else if (o == "==") o = "eq"
	else if (o == "!=") o = "ne"
	else o = (o ~ /</ ? "l" : "g") (o ~ /=/ ? "e" : "t") u
	return w "." o " " (t == "f" && o !~ /^[egnl]/ ? "f32.demote_f64 f64.promote_f32 " : "")
}

# a op b for numbers of type t. Gives "" when it's too large to do here
function fold(o, t, a, b, r, m) {
	if (o == "==") return a == b
	if (o == "!=") return a != b
	if (o == "<") return a < b
	if (o == ">") return a > b
	if (o == "<=") return a <= b
	if (o == ">=") return a >= b
	if (isflo(t)) return ""
	if (o == "/" || o == "%") {
		if (!b) return ""
		r = int(a / b)
		return o == "/" ? r : a - r * b
	}
	if (o == "&" || o == "|" || o == "^") {
		if (wt(t) == "i32") return norm(t, bitop(o, a, b))
		if (a < 0 || b < 0) return ""
		return bitop(o, floor(a / 4294967296), floor(b / 4294967296)) * 4294967296 + bitop(o, a, b)
	}
	if (o == "+") r = a + b
	else if (o == "-") r = a - b
	else if (o == "*") r = a * b
	else {
		m = 1
		if (b < 0 || b > 63) return ""
		while (b-- > 0) m *= 2
		r = o == "<<" ? a * m : floor(a / m)
	}
	if (r > 9007199254740992 || r < -9007199254740992 || (t == "L" && r < 0)) return ""
	return norm(t, r)
}

function ptradd(p, i, neg, s, t) {
	t = ET[p]
	s = size(elem(t))
	i = conv(i, "i")
	if (EK[i] == "c") {
		s *= neg ? -EV[i] : EV[i]
		return EK[p] == "a" ? ex("a", t, EC[p], EO[p] + s) : ex("a", t, val(p), s)
	}
	s = val(i) (s == 1 ? "" : "i32.const " s " i32.mul ")
	if (neg) return ex("v", t, val(p) s "i32.sub ")
	return EK[p] == "a" ? ex("a", t, EC[p] s "i32.add ", EO[p]) : ex("a", t, val(p) s "i32.add ", 0)
}

function bin(o, a, b, t, r, x, y, cmp) {
	a = rval(a); b = rval(b)
	x = ET[a]; y = ET[b]
	cmp = o ~ /^([=!<>]=|[<>])$/
	if (cmp && (x ~ /^p/ || y ~ /^p/)) { a = conv(a, "u"); b = conv(b, "u"); x = y = "u" }
	if (o == "+" && y ~ /^p/) return ptradd(b, a)
	if (x ~ /^p/) {
		if (y !~ /^p/) return ptradd(a, b, o == "-")
		r = size(elem(x))
		return ex("v", "i", val(a) val(b) "i32.sub " (r == 1 ? "" : "i32.const " r " i32.div_s "))
	}
	if (o == "<<" || o == ">>") t = promote(x)
	else t = common(x, y)
	a = conv(a, t); b = conv(b, t)
	if (EK[a] == "c" && EK[b] == "c") {
		r = fold(o, t, EV[a], EV[b])
		if (r != "") return kon(cmp ? "i" : t, r + 0)
	}
	return ex("v", cmp ? "i" : t, val(a) val(b) arith(o, t))
}

function assign(l, r, t, v, k, c) {
	t = ET[l]
	if (isagg(t)) {
		v = tmp("i32")
		c = addr(l) "local.tee " v " " addr(rval(r)) "i32.const " size(t) " call $.cpy "
		k = ex("m", t, c "local.get " v " ", 0)
		ED[k] = addr(l) addr(r) "i32.const " size(t) " call $.cpy "
		return k
	}
	r = conv(r, t)
	if (EK[l] == "r") {
		k = ex("v", t, val(r) "local.tee " EO[l] " ")
		ED[k] = val(r) "local.set " EO[l] " "
		return k
	}
	if (EK[l] != "m") die("this can't be assigned to")
	v = tmp(wt(t))
	k = ex("v", t, where(l) val(r) "local.tee " v " " store(t, offs(l)) "local.get " v " ")
	ED[k] = where(l) val(r) store(t, offs(l))
	return k
}
# l = l op r. With post it gives the old value
function opassign(o, l, r, post, t, a, x, n, v, c, d) {
	t = ET[l]
	if (EK[l] == "r") {
		n = val(conv(bin(o, ex("r", t, "", EO[l]), r), t))
		x = ex("v", t, post ? "local.get " EO[l] " " n "local.set " EO[l] " " : n "local.tee " EO[l] " ")
		ED[x] = n "local.set " EO[l] " "
		return x
	}
	a = tmp("i32")
	v = tmp(wt(t))
	n = val(conv(bin(o, ex("v", t, "local.get " a " " load(t, offs(l))), r), t))
	d = where(l) "local.tee " a " " n store(t, offs(l))
	c = where(l) "local.set " a " "
	if (post) c = c "local.get " a " " load(t, offs(l)) "local.set " v " local.get " a " " n store(t, offs(l))
	else c = c "local.get " a " " n "local.tee " v " " store(t, offs(l))
	x = ex("v", t, c "local.get " v " ")
	ED[x] = d
	return x
}

function is(s) { return X[P] == s && XK[P] != "s" }
function eat(s) {
	if (X[P] != s || XK[P] == "s") return 0
	P++
	return 1
}
function need(s) { if (!eat(s)) die("'" s "' expected") }

function istype(i) {
	if (XK[i] != "i") return 0
	if (X[i] in TW) return 1
	return X[i] in V && VK[V[X[i]]] == "t"
}

# A symbol's use, so it gets written
function uses(s) { if (!((owner, s) in USE)) { USE[owner, s] = 1; DEP[owner, NDEP[owner]++] = s } }
function symbol(s, t) { uses(s); return ex("m", t, "global.get $" s " ", 0) }

# The bytes of a string token, to B from nb on. With wide 4 for each character
function unquote(s, wide, i, n, c, v, h) {
	n = length(s)
	for (i = 2; i < n; i++) {
		c = substr(s, i, 1)
		v = ORD[c]
		if (c == "\\") {
			c = substr(s, ++i, 1)
			if (c in ESC) v = ESC[c]
			else if (c == "x") {
				v = 0
				while (h = index("0123456789abcdef", tolower(substr(s, i + 1, 1)))) { v = v * 16 + h - 1; i++ }
			} else if (c ~ /[0-7]/) {
				v = c
				if (substr(s, i + 1, 1) ~ /[0-7]/) v = v * 8 + substr(s, ++i, 1)
				if (substr(s, i + 1, 1) ~ /[0-7]/) v = v * 8 + substr(s, ++i, 1)
			} else v = ORD[c]
		}
		B[nb++] = v
		if (wide) { B[nb++] = 0; B[nb++] = 0; B[nb++] = 0 }
	}
}
# Reads strings side by side to B, & gives the type
function strtok(wide, i) {
	nb = 0
	if (XK[P] == "L") { wide = 1; P++ }
	while (XK[P] == "s") unquote(X[P++], wide)
	for (i = wide ? 4 : 1; i; i--) B[nb++] = 0
	return wide ? "a" nb / 4 ":i" : "a" nb ":c"
}
function string(t, s, i) {
	t = strtok()
	for (i = 0; i < nb; i++) s = s HEX[B[i]]
	if (!(s in STR)) {
		STR[s] = strat
		STRD[nstr++] = s
		strat += nb
		# strings with 4 bytes a character want to start at a multiple of 4
		while (strat % 4) { strat++; STRD[nstr - 1] = STRD[nstr - 1] "\\00" }
	}
	return ex("m", t, "i32.const " STR[s] " ", 0)
}

function number(s, hi, lo, b, d, i, n, t, l, u, c) {
	s = tolower(s)
	if (s ~ /^0x/ ? s ~ /[.p]/ : s ~ /[.e]/) {
		t = "d"
		if (s ~ /^0x/) {
			lo = 0; n = 0; d = 0
			for (i = 3; (c = substr(s, i, 1)) != "" && c != "p"; i++) {
				if (c == ".") { d = 1; continue }
				lo = lo * 16 + index("0123456789abcdef", c) - 1
				if (d) n -= 4
			}
			n += substr(s, i + 1) + 0
			for (; n > 0; n--) lo *= 2
			for (; n < 0; n++) lo /= 2
			return kon(t, lo)
		}
		if (s ~ /f$/) t = "f"
		return kon(t, s + 0)
	}
	b = 10
	if (s ~ /^0x/) { b = 16; s = substr(s, 3) }
	else if (s ~ /^0[0-7]/) b = 8
	hi = lo = 0
	for (i = 1; d = index(substr("0123456789abcdef", 1, b), substr(s, i, 1)); i++) {
		if (substr(s, i, 1) == "") break
		lo = lo * b + d - 1
		c = floor(lo / 4294967296)
		lo -= c * 4294967296
		hi = hi * b + c
	}
	s = substr(s, i)
	l = s ~ /ll/
	u = s ~ /u/
	if (hi || l) t = u || hi >= 2147483648 ? "L" : "l"
	else t = u || (lo >= 2147483648 && b != 10) ? "u" : lo >= 2147483648 ? "l" : "i"
	if (hi < 2097152) return kon(t, hi * 4294967296 + lo)
	return ex("v", t, k64(hi, lo))
}

function member(e, n, t, s) {
	t = ET[e]
	if (!isagg(t)) die("this isn't a struct")
	s = id(t)
	if (!((s, n) in MO)) die("no member " n)
	return ex("m", MTY[s, n], EC[e], EO[e] + MO[s, n])
}

function builtin(n, a, b, t, c, w) {
	need("(")
	if (n == "va_start") {
		a = assignexpr()
		if (eat(",")) assignexpr()
		need(")")
		return assign(a, ex("r", ET[a], "", valoc))
	}
	if (n == "va_arg") {
		a = assignexpr()
		need(",")
		t = typename()
		need(")")
		a = opassign("+", a, kon("i", 8), 1)
		return ex("m", t, val(a) (isagg(t) ? "i32.load " : ""), 0)
	}
	if (n == "offsetof") {
		a = ex("m", typename(), "", 0)
		need(",")
		a = member(a, X[P++])
		need(")")
		return kon("u", EO[a])
	}
	if (n == "inf" || n == "nan") {
		need(")")
		return ex("v", "d", "i64.const " (n == "inf" ? 2047 : 4095) " i64.const " (n == "inf" ? 52 : 51) " i64.shl f64.reinterpret_i64 ")
	}
	if (!(n in BI)) die("unknown __builtin_" n)
	# its args' types, its type & its code
	split(BI[n], w, "|")
	for (b = 1; b <= length(w[1]); b++) {
		if (b > 1) need(",")
		c = c val(conv(assignexpr(), substr(w[1], b, 1)))
	}
	need(")")
	return ex("v", w[2], c w[3] " ")
}

function call(f, t, n, c, i, a, sig, ret, at, nva, va, sym) {
	f = rval(f)
	t = ET[f]
	if (t !~ /^pF/) die("this isn't a function")
	n = id(elem(t))
	t = FR[n]
	i = nva = 0
	if (isagg(t)) {
		ret = frame(size(t))
		c = "local.get " fp " i32.const " ret " i32.add "
	}
	while (!is(")")) {
		if (i) need(",")
		a = assignexpr()
		if (i < FN[n]) c = c val(conv(a, FP[n, i]))
		else {
			if (!FV[n]) die("too many args")
			a = rval(a)
			if (ET[a] == "f") a = conv(a, "d")
			else if (isint(ET[a])) a = conv(a, promote(ET[a]))
			va[nva++] = a
		}
		i++
	}
	P++
	if (i < FN[n]) die("too few args")
	# those after ... go in the frame, 8 bytes each
	if (nva) at = frame(nva * 8)
	for (i = 0; i < nva; i++) c = c "local.get " fp " " val(va[i]) (isagg(ET[va[i]]) ? "i32.store" memarg(at + i * 8) : store(ET[va[i]], at + i * 8))
	if (FV[n]) c = c (nva ? "local.get " fp " i32.const " at " i32.add " : "i32.const 0 ")
	if (EK[f] == "a" && EC[f] ~ /^global\.get /) {
		sym = substr(EC[f], 13)
		c = c "call $" sym
	} else {
		sig = sigof(n)
		ICALL[sig] = 1
		uses("&" sig)
		c = c val(f) "call $.i" sig " "
	}
	if (ret != "") return ex("m", t, c "local.get " fp " ", ret)
	return ex("v", t, c)
}
# A function's wasm type: letters of its params & _ & its result
function sigof(n, s, i) {
	if (isagg(FR[n])) s = "i"
	for (i = 0; i < FN[n]; i++) s = s SL[wt(FP[n, i])]
	if (FV[n]) s = s "i"
	return s "_" (FR[n] == "v" || isagg(FR[n]) ? "v" : SL[wt(FR[n])])
}

function primary(t, k, e, v) {
	t = X[P]; k = XK[P]
	if (k == "n") { P++; return number(t) }
	if (k == "s" || k == "L" && XK[P + 1] == "s") return string()
	if (k == "L") { P++; t = X[P]; k = "c" }
	if (k == "c") {
		P++
		nb = 0
		unquote(t)
		return kon("i", norm("c", B[0]))
	}
	if (t == "(") {
		P++
		e = expr()
		need(")")
		return e
	}
	if (k != "i") die("expression expected")
	P++
	if (t ~ /^__builtin_/) return builtin(substr(t, 11))
	if (!(t in V)) { P--; die("not declared") }
	v = V[t]
	k = VK[v]
	if (k == "e") return kon("i", VV[v])
	if (k == "r") return ex("r", VT[v], "", VV[v])
	if (k == "m") return ex("m", VT[v], "local.get " fp " ", VV[v])
	if (k == "g") return symbol(VV[v], VT[v])
	P--
	die("not a value")
}

function postfix(e, i) {
	while (1) {
		if (eat("[")) {
			i = expr()
			need("]")
			e = deref(bin("+", e, i))
		} else if (eat("(")) e = call(e)
		else if (eat(".")) e = member(e, X[P++])
		else if (eat("->")) e = member(deref(e), X[P++])
		else if (eat("++")) e = opassign("+", e, kon("i", 1), 1)
		else if (eat("--")) e = opassign("-", e, kon("i", 1), 1)
		else return e
	}
}
function deref(e, t) {
	e = rval(e)
	t = ET[e]
	if (t !~ /^p/) die("this isn't a pointer")
	t = elem(t)
	if (EK[e] == "a") return ex("m", t, EC[e], EO[e])
	return ex("m", t, val(e), 0)
}

function compound(t, c, at, was, wasat, n) {
	if (t ~ /^a:/) t = "a" count(t) ":" elem(t)
	at = frame(size(t))
	was = IC
	IC = ""
	autoinit(t, at)
	c = IC
	IC = was
	return ex("m", t, c "local.get " fp " ", at)
}

function unary(t, e, v) {
	if (XK[P] != "p" && X[P] != "sizeof" && X[P] != "_Alignof") return postfix(primary())
	t = X[P]
	if (t == "(" && istype(P + 1)) {
		P++
		t = typename()
		need(")")
		if (is("{")) return postfix(compound(t))
		e = unary()
		if (t == "v") { v = ex("v", "v", drop(e)); return v }
		e = conv(e, t)
		# it isn't an lvalue
		return EK[e] == "m" && !isagg(t) ? ex("v", t, val(e)) : e
	}
	if (t == "sizeof" || t == "_Alignof") {
		P++
		if (is("(") && istype(P + 1)) {
			P++
			v = typename()
			need(")")
		} else v = ET[unary()]
		return kon("u", t == "sizeof" ? size(v) : align(v))
	}
	if (t == "(") return postfix(primary())
	P++
	if (t == "++" || t == "--") return opassign(substr(t, 1, 1), unary(), kon("i", 1))
	e = unary()
	if (t == "*") return deref(e)
	if (t == "&") {
		if (EK[e] != "m") die("this has no address")
		return ex("a", "p" ET[e], EC[e], EO[e])
	}
	e = rval(e)
	if (t == "!") return EK[e] == "c" ? kon("i", !EV[e]) : ex("v", "i", truth(e) "i32.eqz ")
	e = conv(e, promote(ET[e]))
	if (t == "+") return e
	if (t == "~") return bin("^", e, EK[e] == "c" && ET[e] == "L" ? ex("v", "L", "i64.const -1 ") : kon(ET[e], norm(ET[e], -1)))
	if (t != "-") die("expression expected")
	if (isflo(ET[e])) return EK[e] == "c" && EV[e] ? kon(ET[e], -EV[e]) : ex("v", ET[e], val(e) "f64.neg ")
	return bin("-", kon(ET[e], 0), e)
}

function binary(min, a, o, p, b, c) {
	a = unary()
	while (XK[P] == "p" && (o = X[P]) in BINOP && (p = BINOP[o]) >= min) {
		P++
		b = binary(p + 1)
		if (o == "&&" || o == "||") {
			if (EK[a] == "c" && ((!EV[a]) == (o == "&&") || EK[b] == "c")) { a = kon("i", (!EV[a]) == (o == "&&") ? o == "||" : !!EV[b]); continue }
			b = val(conv(b, "b"))
			c = truth(a) "if (result i32) " (o == "&&" ? b "else i32.const 0 " : "i32.const 1 else " b) "end "
			a = ex("v", "i", c)
		} else a = bin(o, a, b)
	}
	return a
}

function condexpr(a, b, c, t, e) {
	a = binary(1)
	if (!eat("?")) return a
	a = rval(a)
	b = rval(expr())
	need(":")
	c = rval(condexpr())
	t = ET[b]
	if (isint(t) && isint(ET[c]) || isflo(t) || isflo(ET[c])) t = common(promote(t), promote(ET[c]))
	else if (t !~ /^p/ && ET[c] ~ /^p/ || t == "pv" && ET[c] ~ /^p/ && EK[b] == "c") t = ET[c]
	if (t == "v" || ET[c] == "v") return ex("v", "v", truth(a) "if " drop(b) "else " drop(c) "end ")
	if (isagg(t)) return ex("m", t, truth(a) "if (result i32) " addr(b) "else " addr(c) "end ", 0)
	b = conv(b, t); c = conv(c, t)
	if (EK[a] == "c") return EV[a] ? b : c
	e = ex("v", t, truth(a) "if (result " wt(t) ") " val(b) "else " val(c) "end ")
	ED[e] = truth(a) "if " drop(b) "else " drop(c) "end "
	return e
}

function assignexpr(l, o) {
	l = condexpr()
	o = X[P]
	if (XK[P] != "p" || !(o in ASG)) return l
	P++
	if (o == "=") return assign(l, assignexpr())
	return opassign(substr(o, 1, length(o) - 1), l, assignexpr())
}

function expr(a, b, e) {
	a = assignexpr()
	while (eat(",")) {
		b = rval(assignexpr())
		e = isagg(ET[b]) ? ex("m", ET[b], drop(a) EC[b], EO[b]) : ex("v", ET[b], drop(a) val(b))
		ED[e] = drop(a) drop(b)
		a = e
	}
	return a
}
function constant(e) {
	e = condexpr()
	if (EK[e] != "c") die("constant expected")
	return EV[e]
}

# ---- declarations

function bind(n, k, t, v) {
	UN[nun] = n
	UV[nun++] = n in V ? V[n] : ""
	V[n] = ++nvar
	VK[nvar] = k; VT[nvar] = t; VV[nvar] = v; VD[nvar] = depth
	return nvar
}
function enter() { depth++; SCOPE[depth] = nun; FRM[depth] = framecur }
function leave(n) {
	while (nun > SCOPE[depth]) {
		n = UN[--nun]
		if (VK[V[n]] == "r") freeloc(VV[V[n]])
		if (UV[nun] == "") delete V[n]; else V[n] = UV[nun]
	}
	framecur = FRM[depth]
	depth--
}

function structspec(un, n, s, t, at, al, i, a, m, k) {
	if (XK[P] == "i") n = X[P++]
	else n = "." ntag
	if (!(n in TAG)) TAG[n] = ++ntag
	s = TAG[n]
	if (!eat("{")) return "t" s ";"
	at = 0; al = 1; i = 0
	while (!eat("}")) {
		t = declspec()
		do {
			n = is(";")
			m = n ? t : declarator(t)
			n = n ? "" : DN
			if (is(":")) die("no bit-fields")
			a = align(m)
			if (a > al) al = a
			if (un) k = 0
			else at = k = floor((at + a - 1) / a) * a
			if (n == "") {
				# its members can be named as if they were this struct's
				n = "#" i
				for (a = 0; a < SN[id(m)]; a++) {
					DN = SM[id(m), a]
					MO[s, DN] = k + MO[id(m), DN]
					MTY[s, DN] = MTY[id(m), DN]
				}
			}
			MO[s, n] = k
			MTY[s, n] = m
			SM[s, i++] = n
			MI[s, n] = i - 1
			a = m ~ /^a:/ ? 0 : size(m)
			if (!un) at += a
			else if (a > at) at = a
		} while (eat(","))
		need(";")
	}
	SN[s] = i
	SU[s] = un
	SA[s] = al
	SS[s] = floor((at + al - 1) / al) * al
	return "t" s ";"
}
function enumspec(n, v) {
	if (XK[P] == "i") P++
	if (!eat("{")) return "i"
	while (!eat("}")) {
		n = X[P++]
		if (eat("=")) v = constant()
		bind(n, "e", "i", v++)
		eat(",")
	}
	return "i"
}

# The type before the names. Sets STO to static, extern or typedef, & IMP
function declspec(t, w, l, u, sto, imp) {
	while (1) {
		w = X[P]
		if (XK[P] != "i" || !istype(P) || (t != "" && !(w in TW))) break
		if (!(w in TW)) { t = VT[V[w]]; P++; continue }
		P++
		if (w == "static" || w == "extern" || w == "typedef") sto = w
		else if (w == "_Import") {
			need("(")
			imp = X[P] " " X[P + 2]
			P += 4
		} else if (w == "_Alignas") { need("("); while (!eat(")")) P++ }
		else if (w == "struct" || w == "union") t = structspec(w == "union")
		else if (w == "enum") t = enumspec()
		else if (w == "void") t = "v"
		else if (w == "_Bool") t = "b"
		else if (w == "char") t = "c"
		else if (w == "short") t = "s"
		else if (w == "int") { if (t == "") t = "i" }
		else if (w == "long") { l++; if (t == "") t = "i" }
		else if (w == "float") t = "f"
		else if (w == "double") t = "d"
		else if (w == "unsigned") u = 1
		else if (w == "signed") u = 0
	}
	if (t == "") t = "i"
	if (l > 1) t = "l"
	if (u) t = t == "i" ? "u" : toupper(t)
	STO = sto; IMP = imp
	return t
}

# What comes after a name: [..] & (..)
function suffix(t, n, f, i, sto, imp) {
	if (eat("[")) {
		while (X[P] in TW) P++
		n = is("]") ? "" : constant()
		need("]")
		t = suffix(t)
		return "a" n ":" t
	}
	if (!eat("(")) return t
	f = ++nfunc
	FN[f] = i = 0
	sto = STO; imp = IMP
	if (X[P] == "void" && X[P + 1] == ")") P++
	else if (is(")")) die("a function needs a prototype")
	while (!eat(")")) {
		if (i) need(",")
		if (eat("...")) { FV[f] = 1; continue }
		n = declarator(declspec())
		if (n ~ /^a/) n = "p" elem(n)
		if (n ~ /^F/) n = "p" n
		FP[f, i] = n
		FPN[f, i] = DN
		FN[f] = ++i
	}
	STO = sto; IMP = imp
	FR[f] = suffix(t)
	return "F" f ";"
}
# A name with what's round it, for base type t. Gives the type, & the name in DN
function declarator(t, at, d, n) {
	while (1) {
		if (eat("*")) t = "p" t
		else if (X[P] in QUAL) P++
		else break
	}
	if (is("(") && (X[P + 1] == "*" || X[P + 1] == "(")) {
		at = ++P
		for (d = 1; d; P++) if (is("(")) d++; else if (is(")")) d--
		t = suffix(t)
		d = P
		P = at
		t = declarator(t)
		P = d
		return t
	}
	n = ""
	if (XK[P] == "i" && !(X[P] in TW)) n = X[P++]
	t = suffix(t)
	DN = n
	return t
}
function typename() { return declarator(declspec()) }

# ---- initializers. They go to the frame, adding code to IC, or with STAT set to DAT & REL

function put(t, o, e, sym, v, n, i) {
	if (DRY) return
	e = conv(e, t)
	if (!STAT) {
		IC = IC "local.get " fp " " val(e) store(t, o)
		return
	}
	if (EK[e] == "a") {
		if (EC[e] ~ /^i32\.const/) v = substr(EC[e], 11) + EO[e]
		else if (EC[e] ~ /^global\.get [^ ]+ $/) { REL[nrel++] = o " " substr(EC[e], 13) EO[e]; return }
		else die("constant expected")
	} else if (EK[e] != "c") die("constant expected")
	else v = EV[e]
	n = size(t)
	if (t == "d") { bits(v); four(o, LO); four(o + 4, HI) }
	else if (t == "f") die("no float data")
	else if (n == 8) { four(o, v - floor(v / 4294967296) * 4294967296); four(o + 4, norm("u", floor(v / 4294967296))) }
	else for (v = norm("u", v); n--; v = floor(v / 256)) DAT[o++] = v % 256
}
function four(o, v, i) { for (i = 0; i < 4; i++) { DAT[o + i] = v % 256; v = floor(v / 256) } }

# Reads what t at o starts with. With top it can have braces round it
function init(t, o, e, at, n, i) {
	if (t ~ /^a[0-9]*:[cCiu]$/ && (XK[P] ~ /[sL]/ || (is("{") && XK[P + 1] ~ /[sL]/ && t !~ /[iu]$/))) {
		n = eat("{")
		strtok()
		if (n) { eat(","); need("}") }
		n = t ~ /[iu]$/ ? 4 : 1
		if (len(t) != "" && nb > size(t)) nb = size(t)
		MAXI = nb / n
		if (DRY) return
		for (i = 0; i < nb; i += n) {
			if (STAT) { DAT[o + i] = B[i]; for (e = 1; e < n; e++) DAT[o + i + e] = 0 }
			else if (B[i]) IC = IC "local.get " fp " i32.const " B[i] (n == 1 ? " i32.store8" : " i32.store") memarg(o + i)
		}
		return
	}
	if (isagg(t) && !is("{")) {
		at = P
		e = assignexpr()
		if (isagg(ET[e])) {
			if (!DRY) IC = IC "local.get " fp " i32.const " o " i32.add " addr(e) "i32.const " size(t) " call $.cpy "
			return
		}
		P = at
	}
	if (t !~ /^[at]/) {
		n = eat("{")
		put(t, o, assignexpr())
		if (n) { eat(","); need("}") }
		return
	}
	n = eat("{")
	list(t, o, n)
}
function list(t, o, braces, i, s, n, m) {
	if (t ~ /^a/) { n = len(t) == "" ? 1e9 : len(t); s = size(elem(t)) }
	else n = SU[id(t)] ? 1 : SN[id(t)]
	i = m = 0
	while (!is("}")) {
		if (braces && is(".")) {
			i = MI[id(t), X[P + 1]]
			P += 2
			need("=")
		} else if (braces && is("[")) {
			P++
			i = constant()
			need("]")
			need("=")
		}
		if (t ~ /^a/) init(elem(t), o + i * s)
		else init(MTY[id(t), SM[id(t), i]], o + MO[id(t), SM[id(t), i]])
		if (++i > m) m = i
		if (!braces && (i >= n || X[P + 1] == "}")) break
		if (!eat(",")) break
		if (!braces && (is(".") || is("["))) { P--; break }
	}
	if (braces) need("}")
	MAXI = m
}
# How many things the initializer has for t, an array with no length yet
function count(t, at, was, n) {
	at = P
	was = DRY
	DRY = 1
	init(t, 0)
	n = MAXI
	DRY = was
	P = at
	return n
}
function autoinit(t, o, was) {
	was = STAT
	STAT = 0
	if (!isagg(t) || is("{")) IC = IC "local.get " fp " i32.const " o " i32.add i32.const 0 i32.const " size(t) " call $.set "
	init(t, o)
	STAT = was
}
# A variable's data
function statinit(s, t, was, own, d, i, n) {
	was = STAT
	own = owner
	owner = s
	STAT = 1
	split("", DAT)
	nrel = 0
	init(t, 0)
	n = 0
	for (i in DAT) if (DAT[i] && i + 1 > n) n = i + 1
	for (i = 0; i < nrel; i++) {
		GREL[s, i] = REL[i]
		if (REL[i] + 4 > n) n = REL[i] + 4
	}
	for (i = 0; i < n; i++) d = d HEX[DAT[i] + 0]
	GDAT[s] = d
	NREL[s] = nrel
	owner = own
	STAT = was
}

# A name at file scope, or one in a function that's static or extern
function global(n, t, s, v) {
	if (n in V && VK[V[n]] == "g" && (!depth || STO == "extern")) {
		v = V[n]
		s = VV[v]
		if (VT[v] !~ /^a[0-9]/) VT[v] = t
	} else {
		s = n == "main" ? "__main" : STO == "static" ? n "." nstat++ : n
		v = bind(n, "g", t, s)
	}
	if (IMP != "") { IMPORT[s] = IMP; GTYPE[s] = t }
	if (t ~ /^F/) return s
	if (eat("=")) {
		if (t ~ /^a:/) VT[v] = t = "a" count(t) ":" elem(t)
		GSIZE[s] = size(t)
		statinit(s, t)
	} else if (STO != "extern" && !(s in GSIZE)) GSIZE[s] = size(t)
	return s
}

function local(n, t, v, l, o) {
	if (t ~ /^F/ || STO == "static" || STO == "extern") { global(n, t); return }
	if (isagg(t) || t ~ /^a/ || n in ADDR) {
		if (is("=") && t ~ /^a:/) { P++; t = "a" count(t) ":" elem(t); P-- }
		o = frame(size(t))
		v = bind(n, "m", t, o)
		if (!eat("=")) return
		IC = ""
		autoinit(t, o)
		code(IC)
		return
	}
	l = newloc(wt(t))
	v = bind(n, "r", t, l)
	if (eat("=")) {
		o = eat("{")
		code(val(conv(assignexpr(), t)) "local.set " l " ")
		if (o) need("}")
	}
}

# A declaration, at file scope or in a function
function declaration(t, u, sto, first) {
	if (eat("_Static_assert")) { while (!eat(";")) P++; return }
	t = declspec()
	sto = STO
	if (eat(";")) return
	first = 1
	while (1) {
		u = declarator(t)
		if (DN == "") die("name expected")
		STO = sto
		if (sto == "typedef") bind(DN, "t", u)
		else if (depth) { local(DN, u); endtmp() }
		else {
			u = global(DN, u) SUBSEP u
			if (first && is("{")) { fundef(substr(u, 1, index(u, SUBSEP) - 1), substr(u, index(u, SUBSEP) + 1)); return }
		}
		first = 0
		if (!eat(",")) break
	}
	need(";")
}

# ---- statements

function code(s) { if (s != "") O[no++] = s }

function stmt(t, e, n, b, c, i, v, x, m, w) {
	t = X[P]
	if (XK[P] == "p") {
		if (eat(";")) return
		if (eat("{")) {
			enter()
			while (!eat("}")) blockitem()
			leave()
			return
		}
	} else if (XK[P] == "i") {
		if (t == "if") {
			P++
			need("(")
			e = expr()
			need(")")
			code(truth(e) "if ")
			endtmp()
			stmt()
			if (eat("else")) { code("else "); stmt() }
			code("end ")
			return
		}
		if (t == "while" || t == "for" || t == "do") {
			P++
			n = ++nlab
			b = brk; c = cont
			brk = cont = n
			enter()
			e = x = 0
			if (t != "do") {
				need("(")
				if (t == "for") {
					if (istype(P)) declaration()
					else if (!eat(";")) { code(drop(expr())); endtmp(); need(";") }
				}
				if (!is(";") && !is(")")) e = expr()
				if (t == "for") {
					need(";")
					if (!is(")")) x = expr()
				}
				need(")")
			}
			code("block $b" n " loop $l" n " " (e && !(EK[e] == "c" && EV[e]) ? truth(e) "i32.eqz br_if $b" n " " : "") "block $c" n " ")
			if (x) x = drop(x); else x = ""
			endtmp()
			stmt()
			if (t == "do") {
				need("while")
				need("(")
				e = expr()
				need(")")
				need(";")
				x = truth(e) "br_if $l" n " "
				endtmp()
			} else x = x "br $l" n " "
			code("end " x "end end ")
			leave()
			brk = b; cont = c
			return
		}
		if (t == "switch") {
			P++
			need("(")
			e = expr()
			need(")")
			e = conv(e, promote(ET[e]))
			n = ++nlab
			b = brk
			brk = n
			w = ET[e]
			v = newloc(wt(w))
			code(val(e) "local.set " v " ")
			endtmp()
			# the jumps go here once the cases are known
			i = no
			code(" ")
			x = sw
			sw = n
			NCASE[n] = 0
			DEF[n] = ""
			SWT[n] = w
			stmt()
			code("end ")
			m = ""
			for (c = NCASE[n]; c; c--) m = m "block $s" n "." c " "
			for (c = 1; c <= NCASE[n]; c++) if ((n, c) in CASE) m = m "local.get " v " " kcode(w, CASE[n, c]) wt(w) ".eq br_if $s" n "." c " "
			O[i] = "block $b" n " " m "br $" (DEF[n] ? "s" n "." DEF[n] : "b" n) " "
			freeloc(v)
			sw = x
			brk = b
			return
		}
		if (t == "case" || t == "default") {
			P++
			c = ++NCASE[sw]
			if (t == "case") CASE[sw, c] = norm(SWT[sw], constant())
			else DEF[sw] = c
			need(":")
			code("end ")
			if (!is("}")) stmt()
			return
		}
		if (t == "break" || t == "continue") {
			P++
			need(";")
			code(t == "break" ? "br $b" brk " " : "br $c" cont " ")
			return
		}
		if (t == "return") {
			P++
			if (!is(";")) {
				e = expr()
				if (isagg(rett)) code("local.get 0 " addr(conv(e, rett)) "i32.const " size(rett) " call $.cpy ")
				else if (rett == "v") code(drop(e))
				else code(val(conv(e, rett)))
				endtmp()
			}
			need(";")
			code("\1")
			return
		}
		if (t == "goto") {
			code("br $g" X[P + 1] " ")
			P += 2
			need(";")
			return
		}
		if (X[P + 1] == ":") {
			P += 2
			if (t in LABEL) code("end ")
			if (!is("}")) stmt()
			return
		}
	}
	code(drop(expr()))
	endtmp()
	need(";")
}
function blockitem() {
	if (istype(P) && X[P + 1] != ":" || X[P] == "_Static_assert") declaration()
	else stmt()
}

function fundef(s, t, n, i, d, p, w, a, pre, np) {
	n = id(t)
	GTYPE[s] = t
	owner = s
	rett = FR[n]
	# names whose address is taken are kept in memory. Where that isn't sure, they are too
	split("", ADDR); split("", LABEL); split("", a)
	d = 0
	for (i = P;; i++) {
		w = X[i]
		if (w == "{" && XK[i] == "p") d++
		else if (w == "}" && XK[i] == "p") { if (!--d) break }
		else if (w == "&" && XK[i + 1] == "i") {
			p = XK[i - 1]
			if ((p == "p" && X[i - 1] != "]" || X[i - 1] == "return") && X[i + 2] !~ /^(\[|->|\.)$/) ADDR[X[i + 1]] = 1
		} else if (w == "goto") a[X[i + 1]] = 1
		else if (d == 1 && w in a && X[i + 1] == ":" && X[i - 1] ~ /^[;}]$/) pre = "block $g" w " " pre
		if (i >= xn) die("this function has no end")
	}
	for (w in a) if (index(" " pre, " $g" w " ")) LABEL[w] = 1; else die("goto " w " is too hard")
	no = nloc = ntu = framecur = framemax = 0
	NFR["i32"] = NFR["i64"] = NFR["f64"] = 0
	enter()
	np = 0
	if (isagg(rett)) LOC[nloc++] = "i32"
	for (i = 0; i < FN[n]; i++) LOC[nloc++] = wt(FP[n, i])
	if (FV[n]) { valoc = nloc; LOC[nloc++] = "i32" }
	np = nloc
	osp = nloc++; fp = nloc++
	LOC[osp] = LOC[fp] = "i32"
	p = isagg(rett) ? 1 : 0
	for (i = 0; i < FN[n]; i++) {
		w = FP[n, i]
		if (isagg(w)) {
			d = frame(size(w))
			bind(FPN[n, i], "m", w, d)
			code("local.get " fp " i32.const " d " i32.add local.get " p + i " i32.const " size(w) " call $.cpy ")
		} else if (FPN[n, i] in ADDR) {
			d = frame(8)
			bind(FPN[n, i], "m", w, d)
			code("local.get " fp " local.get " p + i " " store(w, d))
		} else bind(FPN[n, i], "r", w, p + i)
	}
	code(pre)
	P++
	while (!eat("}")) blockitem()
	leave()
	w = framemax ? "local.get " osp " global.set $.sp " : ""
	d = ""
	for (i = 0; i < no; i++) d = d (O[i] == "\1" ? w "return " : O[i]) "\n"
	d = d (rett == "v" || isagg(rett) ? w : s == "__main" ? "i32.const 0 " w : "unreachable ")
	if (framemax) d = "global.get $.sp local.tee " osp " i32.const " floor((framemax + 15) / 16) * 16 " i32.sub local.tee " fp " global.set $.sp\n" d
	p = ""
	for (i = np; i < nloc; i++) p = p " " LOC[i]
	GDEF[s] = "(func $" s sigwat(sigof(n)) " (local" p ")\n" d ")"
	owner = ""
	en = 0
}
function sigwat(g, i, s, c) {
	i = index(g, "_")
	for (c = 1; c < i; c++) s = s " " WL[substr(g, c, 1)]
	c = substr(g, i + 1)
	return (i > 1 ? " (param" s ")" : "") (c == "v" ? "" : " (result " WL[c] ")")
}

# ---- the program

function words(a, s, n, i, w) {
	n = split(s, w, " ")
	for (i = 1; i <= n; i++) a[w[i]] = 1
}
function table(a, s, n, i, w) {
	n = split(s, w, " ")
	for (i = 1; i < n; i += 2) a[w[i]] = w[i + 1]
}

# Marks s & all it uses
function reach(s, i, n) {
	if (s in LIVE) return
	LIVE[s] = 1
	LIST[nlive++] = s
	n = NDEP[s] + 0
	for (i = 0; i < n; i++) reach(DEP[s, i])
}

function hex4(v, i, s) {
	for (i = 0; i < 4; i++) { s = s HEX[v % 256]; v = floor(v / 256) }
	return s
}

function finish(i, j, s, at, a, d, n, g, p, c, bad) {
	reach("_start")
	# addresses & functions' numbers
	at = floor((strat + 15) / 16) * 16
	for (i = 0; i < nlive; i++) {
		s = LIST[i]
		if (s ~ /^&/) continue
		if (s in GSIZE) { AT[s] = at; at = floor((at + GSIZE[s] + 15) / 16) * 16 }
		else if (s in GDEF || s in IMPORT) AT[s] = ++n
		else if (s != "__heap_base") { print "cc0: " s " isn't defined" >"/dev/stderr"; bad = 1 }
	}
	if (bad) exit 1
	AT["__heap_base"] = at
	print "(module"
	for (i = 0; i < nlive; i++) if ((s = LIST[i]) in IMPORT) print "(import " IMPORT[s] " (func $" s sigwat(sigof(id(GTYPE[s]))) "))"
	print "(memory (export \"memory\") " floor(at / 65536) + 2 ")"
	print "(global $.sp (mut i32) (i32.const " STACK "))"
	for (i = 0; i < nlive; i++) if ((s = LIST[i]) in AT) print "(global $" s " i32 (i32.const " AT[s] "))"
	for (i = 0; i < nlive; i++) {
		s = LIST[i]
		if (s in GDEF && !(s in IMPORT)) {
			if (s == "_start") sub(/^\(func \$_start/, "& (export \"_start\")", GDEF[s])
			print GDEF[s]
		}
	}
	# a call through a pointer looks for the function with that number
	for (i = 0; i < nlive; i++) if ((g = LIST[i]) ~ /^&/) {
		g = substr(g, 2)
		p = index(g, "_")
		a = ""
		for (j = 1; j < p; j++) a = a "local.get " j - 1 " "
		print "(func $.i" g sigwat(substr(g, 1, p - 1) "i" substr(g, p))
		for (j = 0; j < nlive; j++) {
			s = LIST[j]
			if (s in GTYPE && !(s in GSIZE) && sigof(id(GTYPE[s])) == g)
				print "local.get " p - 1 " i32.const " AT[s] " i32.eq if " a "call $" s " return end"
		}
		print "unreachable )"
	}
	# copies n bytes, also where the two overlap
	print "(func $.cpy (param $d i32) (param $s i32) (param $n i32) (local $i i32)"
	print "local.get $d local.get $s i32.sub local.get $n i32.ge_u if"
	print "block $b loop $l local.get $i i32.const 8 i32.add local.get $n i32.gt_u br_if $b"
	print "local.get $d local.get $i i32.add local.get $s local.get $i i32.add i64.load i64.store"
	print "local.get $i i32.const 8 i32.add local.set $i br $l end end"
	print "block $b loop $l local.get $i local.get $n i32.ge_u br_if $b"
	print "local.get $d local.get $i i32.add local.get $s local.get $i i32.add i32.load8_u i32.store8"
	print "local.get $i i32.const 1 i32.add local.set $i br $l end end else"
	print "block $b loop $l local.get $n i32.eqz br_if $b local.get $n i32.const 1 i32.sub local.set $n"
	print "local.get $d local.get $n i32.add local.get $s local.get $n i32.add i32.load8_u i32.store8 br $l end end end )"
	print "(func $.set (param $d i32) (param $c i32) (param $n i32)"
	print "block $b loop $l local.get $n i32.eqz br_if $b local.get $n i32.const 1 i32.sub local.tee $n"
	print "local.get $d i32.add local.get $c i32.store8 br $l end end )"
	for (i = 0; i < nstr; i++) d = d " \"" STRD[i] "\"\n"
	print "(data (i32.const " STACK ")\n" d ")"
	for (i = 0; i < nlive; i++) {
		s = LIST[i]
		if (!(s in GDAT) || GDAT[s] == "") continue
		d = GDAT[s]
		for (j = 0; j < NREL[s]; j++) {
			split(GREL[s, j], a1, " ")
			d = substr(d, 1, a1[1] * 3) hex4(AT[a1[2]] + a1[3]) substr(d, a1[1] * 3 + 13)
		}
		print "(data (i32.const " AT[s] ") \"" d "\")"
	}
	print ")"
}

BEGIN {
	words(PUN, "... <<= >>= -> ++ -- << >> <= >= == != && || *= /= %= += -= &= ^= |= ##")
	words(ASG, "= *= /= %= += -= &= ^= |= <<= >>=")
	words(QUAL, "const volatile restrict _Atomic")
	words(TW, "const volatile restrict _Atomic static extern typedef inline register _Noreturn _Alignas _Import struct union enum void _Bool char short int long float double signed unsigned")
	table(BINOP, "|| 1 && 2 | 3 ^ 4 & 5 == 6 != 6 < 7 > 7 <= 7 >= 7 << 8 >> 8 + 9 - 9 * 10 / 10 % 10")
	table(SZ, "b 1 c 1 C 1 s 2 S 2 i 4 u 4 f 4 l 8 L 8 d 8")
	table(LD, "b i32.load8_u c i32.load8_s C i32.load8_u s i32.load16_s S i32.load16_u i i32.load u i32.load p i32.load l i64.load L i64.load d f64.load")
	table(ST, "b i32.store8 c i32.store8 C i32.store8 s i32.store16 S i32.store16 i i32.store u i32.store p i32.store l i64.store L i64.store d f64.store")
	table(SL, "i32 i i64 l f64 d")
	table(WL, "i i32 l i64 d f64")
	table(ESC, "n 10 t 9 r 13 a 7 b 8 f 12 v 11")
	table(BI, "fabs d|d|f64.abs ceil d|d|f64.ceil floor d|d|f64.floor trunc d|d|f64.trunc rint d|d|f64.nearest sqrt d|d|f64.sqrt copysign dd|d|f64.copysign clz u|i|i32.clz ctz u|i|i32.ctz popcount u|i|i32.popcnt clzll L|l|i64.clz ctzll L|l|i64.ctz bits d|L|i64.reinterpret_f64 frombits L|d|f64.reinterpret_i64 memsize |i|memory.size memgrow i|i|memory.grow trap |v|unreachable")
	BI["fbits"] = "f|u|f32.demote_f64 i32.reinterpret_f32"
	BI["ffrombits"] = "u|f|f32.reinterpret_i32 f64.promote_f32"
	BI["throw"] = "i|v|unreachable"
	BI["memcpy"] = "iii|v|call $.cpy"
	BI["memset"] = "iii|v|call $.set"
	for (i = 0; i < 256; i++) {
		ORD[sprintf("%c", i)] = i
		HEX[i] = sprintf("\\%02x", i)
	}
	STACK = strat = 1048576
	incdir = ARGV[1]
	for (arg = 2; arg < ARGC; arg++) {
		split("", MB); split("", MA); split("", MT); split("", V); split("", TAG)
		xn = tn = sp = depth = nun = P = 0
		define("__waxos__ 1")
		define("__FILE__ \"\"")
		define("__LINE__ 0")
		readfile(ARGV[arg])
		while (P < xn) if (!eat(";")) declaration()
	}
	finish()
	exit failed
}
