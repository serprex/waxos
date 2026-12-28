# Makes a module of random funcs with atomic ops, as wat. The same seed gives the same one. See test.sh
#   awk -v seed=N -f atomics.awk     & with -v mems=1 it has more than one memory
# Each is f:N, ()->i64. What it gives has all the ops gave, & the memory "m" is compared after all of them, as are "m1" & "m2". Some trap: at an
# address that's no multiple of the size, or past the end. Odd seeds have a shared memory. All else that uses a memory is there too, as it can grow

function r(n) { return int(rand() * n) }
function pick(s,  a) { return a[1 + r(split(s, a, " "))] }
# a constant of 32 or 64 bits. Many are small or have the same low bytes, so cmpxchg finds what it wants now & then
function con(t,  k) {
	k = r(6)
	if (k < 3) return "(" t ".const " pick("0 1 -1 0x11 0x111 0x1111 0x11111 0x80 0x8000 0x7fffffff 0x80000000 0xff 0xffff") ")"
	if (k < 5 && t == "i64") return sprintf("(i64.const 0x%04x%04x%04x%04x)", r(65536), r(65536), r(65536), r(65536))
	return sprintf("(%s.const 0x%04x%04x)", t, r(65536), r(65536))
}
# locals 0 to 2 are i32, 3 to 5 i64
function loc(t) { return (t == "i64" ? 3 : 0) + r(3) }
function val(t, deep,  k) {
	k = r(deep > 2 ? 5 : 10)
	if (k < 2) return con(t)
	if (k < 5) return "(local.get " loc(t) ")"
	if (k < 6) return "(local.tee " loc(t) " " val(t, deep + 1) ")"
	if (k < 8) return "(" t "." pick("add sub xor mul") " " val(t, deep + 1) " " val(t, deep + 1) ")"
	return atom(t, deep + 1)
}
# which memory an op uses, with how many pages it has at first in pages
function mem(  k) {
	pages = 1
	if (!mems) return ""
	k = r(3)
	pages = k == 1 ? 2 : 1
	return "$m" k " "
}
# the memory, an address for n bytes, & the offset
function addr(n) { return mem() where(n) }
function where(n,  a, o, k) {
	o = r(3) ? 0 : n * r(9)
	k = bad ? r(12) : 11
	if (k == 0) return "offset=" (o + 1) " " "(i32.const " n * r(8) ")"
	if (k == 1) return "offset=" o " (i32.const " (n * r(8) + 1 + r(7)) ")"
	if (k == 2) return "offset=" o " (i32.const " (65536 * pages - n * r(3)) ")"
	if (k == 3) return "offset=" pick("0x7ffffff8 0x80000000 0xfffffff8 0xffff0000") " (i32.const " pick("0 8 -8") ")"
	if (r(3)) return "offset=" o " (i32.const " n * r(int(64 / n)) ")"
	return "offset=" o " (i32.and (local.get " loc("i32") ") (i32.const " (64 - n) "))"
}
function size(t) {
	bits = pick(t == "i64" ? "8 16 32 64" : "8 16 32")
	return bits / 8
}
# an atomic op that gives a t
function atom(t, deep,  k, n, w, u, s) {
	n = size(t)
	w = n * 8 == (t == "i64" ? 64 : 32) ? "" : n * 8
	u = w ? "_u" : ""
	k = r(10)
	s = addr(n)
	if (k < 2) return "(" t ".atomic.load" w u " " s ")"
	if (k < 5) return "(" t ".atomic.rmw" w ".cmpxchg" u " " s " " val(t, deep) " " val(t, deep) ")"
	return "(" t ".atomic.rmw" w "." pick("add sub and or xor xchg") u " " s " " val(t, deep) ")"
}
function store(t,  n, w) {
	n = size(t)
	w = n * 8 == (t == "i64" ? 64 : 32) ? "" : n * 8
	return "(" t ".atomic.store" w " " addr(n) " " val(t, 0) ")"
}
# what isn't atomic
function plain(  k, m) {
	k = r(16)
	m = mem()
	if (k < 1) return "(call $mix (i64.extend_i32_s (memory.grow " m "(i32.const " r(3) "))))"
	if (k < 4) return "(call $mix (i64.extend_i32_u (memory.size " m ")))"
	if (k < 6) return "(memory.copy " m mem() "(i32.const " r(300) ") (i32.const " r(300) ") (i32.const " r(100) "))"
	if (k < 8) return "(memory.fill " m "(i32.const " r(300) ") " val("i32", 2) " (i32.const " r(100) "))"
	if (k < 9) return "(memory.init " m "$d (i32.const " r(300) ") (i32.const " r(8) ") (i32.const " r(9) "))"
	if (k < 10 && bad) return "(memory." (r(2) ? "copy " m mem() : "fill " m) " (i32.const " 65536 * (1 + r(4)) - r(9) ") (i32.const 9) (i32.const " r(12) "))"
	if (k < 13) return "(i64.store " m "offset=" r(99) " (i32.const " r(200) ") " val("i64", 2) ")"
	if (k < 14) return "(v128.store " m "offset=" r(99) " (i32.const " r(200) ") (v128.load " mem() "(i32.const " r(200) ")))"
	return "(call $mix (i64.load" pick("8_u 16_s 32_u") " " m "offset=" r(99) " (i32.const " (bad && !r(4) ? 65536 * pages - 6 : r(200)) ")))"
}
function op(  k) {
	if (!r(3)) print plain()
	k = r(10)
	if (k < 2) print store(pick("i32 i64"))
	else if (k < 3) print "(atomic.fence)"
	else if (k < 7) print "(call $mix " atom("i64", 0) ")"
	else print "(call $mix (i64.extend_i32_s " atom("i32", 0) "))"
}
# with more memories there are some that aren't always done, as code after those can't tell which one is in the registers
function ops() {
	if (!mems || r(4)) { op(); return }
	print "(if (param i64) (result i64) (i32.and (local.get " loc("i32") ") (i32.const " pick("1 2 4 8") ")) (then"
	op()
	if (r(2)) { print ") (else"; op() }
	print "))"
}
BEGIN {
	srand(seed)
	print "(module (memory $m0 (export \"m\") 1 4" (seed % 2 ? " shared" : "") ")"
	if (mems) print "(memory $m1 (export \"m1\") 2 5" (seed % 3 ? " shared" : "") ") (memory $m2 (export \"m2\") 1 3)"
	print "(data $d \"0123456789abcdef\")"
	printf "(data (i32.const 0) \""
	for (i = 0; i < 192; i++) printf "\\%02x", r(3) ? 17 : r(256)
	print "\")"
	print "(func $mix (param i64 i64) (result i64) (i64.add (i64.mul (local.get 0) (i64.const 31)) (local.get 1)))"
	for (f = 0; f < 40; f++) {
		bad = r(4) == 0
		printf "(func (export \"f%d\") (result i64) (local i32 i32 i32 i64 i64 i64)\n", f
		for (i = 0; i < 3; i++) printf "(local.set %d %s) (local.set %d %s)\n", i, con("i32"), i + 3, con("i64")
		# some stay on the stack all the while, so there are few registers left
		held = r(3) ? r(3) : 6 + r(6)
		for (i = 0; i < held; i++) print r(2) ? val("i64", 2) : "(i64.extend_i32_u " val("i32", 2) ")"
		print "(i64.const 7)"
		for (i = 2 + r(8); i; i--) ops()
		for (i = 0; i < held; i++) print "(call $mix)"
		for (i = 0; i < 3; i++) printf "(call $mix (i64.extend_i32_u (local.get %d))) (call $mix (local.get %d))\n", i, i + 3
		print ")"
	}
	print ")"
}
