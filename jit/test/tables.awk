# br_tables of many sizes, whose cases next to each other often go to the same label. Each size is there 3 times:
#   a: labels take nothing. One is a loop's, which takes 7 from the index & goes on
#   b: labels take a value, which moves, as there's another below it. One is the func's
#   c: as a, with a constant index
function rnd(n) { seed = (seed * 16807) % 2147483647; return seed % n }
# which case index x picks
function pick(x) { return to[x >= 0 && x < n ? x : n] }
function ask(x,  c, y) {
	y = x - 7
	while ((c = pick(y)) == labels) y -= 7
	printf "(assert_return (invoke \"a%d\" (i32.const %d)) (i32.const %d))\n", t, x, c + 100
	c = pick(x)
	printf "(assert_return (invoke \"b%d\" (i32.const %d)) (i32.const %d))\n", t, x, c == labels ? 5 : c * 10 + 5
}
function table(k,  i) {
	printf "(br_table"
	# in a the loop is the innermost, in b the func the outermost
	for (i = 0; i <= n; i++) printf " %d", k == "a" ? (to[i] == labels ? 0 : to[i] + 1) : to[i]
}
BEGIN {
	seed = 7
	sizes = split("1 2 3 4 5 6 7 8 9 10 11 16 17 31 60 90 126 127 128 129 130 200 300", size, " ")
	for (t = 1; t <= sizes; t++) {
		labels = size[t] < 40 ? size[t] : 40
		n = 0
		last = -1
		for (r = 1; r <= size[t]; r++) {
			do c = rnd(labels + 1); while (c == last || r == size[t] && c == labels)
			last = c
			for (i = r == size[t] ? 0 : rnd(3); i >= 0; i--) to[n++] = c
		}
		n--
		print "(module"
		printf "(func (export \"a%d\") (param i32) (result i32)\n", t
		for (i = 0; i < labels; i++) printf "(block "
		printf "(loop (local.set 0 (i32.sub (local.get 0) (i32.const 7))) "
		table("a")
		print " (local.get 0))))"
		for (i = 0; i < labels; i++) printf "(return (i32.const %d))%s\n", i + 100, i < labels - 1 ? ")" : ""
		print ")"
		printf "(func (export \"b%d\") (param i32) (result i32)\n", t
		for (i = 0; i < labels; i++) printf "(block (result i32) "
		printf "(i32.const 9) (i32.const 5) "
		table("b")
		print " (local.get 0)))"
		for (i = 0; i < labels; i++) printf "(return (i32.add (i32.const %d)))%s\n", i * 10, i < labels - 1 ? ")" : ""
		print ")"
		c = rnd(n + 1)
		printf "(func (export \"c%d\") (result i32)\n", t
		for (i = 0; i <= labels; i++) printf "(block "
		table("c")
		printf " (i32.const %d)))\n", c
		for (i = 0; i <= labels; i++) printf "(return (i32.const %d))%s\n", i, i < labels ? ")" : ""
		print "))"
		printf "(assert_return (invoke \"c%d\") (i32.const %d))\n", t, pick(c)
		for (i = 0; i <= n + 8; i++) ask(i)
		ask(-1)
		ask(-2147483641)
		ask(2147483647)
	}
}
