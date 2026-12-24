# s with C's escapes done, but for \u & \U. A \ before anything else stays
function cstr(s,   out, i, c, v, n) {
	while (i = index(s, "\\")) {
		out = out substr(s, 1, i - 1)
		c = substr(s, i + 1, 1)
		s = substr(s, i + 2)
		if (c ~ /^[0-7]/) {
			v = c
			for (n = 1; n < 3 && s ~ /^[0-7]/; n++) { v = v * 8 + substr(s, 1, 1); s = substr(s, 2) }
			out = out sprintf("%c", v % 256)
		} else if (c == "x" && s ~ /^[0-9A-Fa-f]/) {
			v = 0
			for (; s ~ /^[0-9A-Fa-f]/; s = substr(s, 2)) v = (v * 16 + index("0123456789abcdef", tolower(substr(s, 1, 1))) - 1) % 256
			out = out sprintf("%c", v)
		} else if (n = index("abfnrtv\\\"'?", c)) out = out substr("\a\b\f\n\r\t\v\\\"'?", n, 1)
		else out = out "\\" c
	}
	return out s
}
