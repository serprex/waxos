# makes a new dir in $TMPDIR or /tmp, & gives its name, or "" when it can't.
# mkdir fails when the name is taken, so no two programs get the same one. Needs q, which quotes for sh
function tmpdir(name,   p, n, bad) {
	p = (ENVIRON["TMPDIR"] != "" ? ENVIRON["TMPDIR"] : "/tmp") "/" name "."
	for (n = 0; bad < 5; n++) {
		if (!system("mkdir -m 700 " q(p n) " 2>/dev/null")) return p n
		# it can be that the one there was just removed, so this tries a few more
		if (system("[ -e " q(p n) " ]")) bad++
	}
	return ""
}
