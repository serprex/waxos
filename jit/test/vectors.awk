# Writes a module with random funcs that use vectors, as text, for test.sh. The spec's tests have few with values in registers
#   awk -v seed=N [-v plain=1] -f vectors.awk
# plain has the same funcs, but with other ops in place of relaxed ones, that do what the compiler takes them to be
# First one func for each op, with what it takes in a register, a local or a constant. Then some with all sorts, branches & calls too
function R(n) { return int(rand() * n) }
function o(s) {
	if (plain && s ~ /relaxed/) {
		if (s ~ /laneselect/) s = "v128.bitselect"
		else if (s ~ /madd|dot/) s = "call $" s
		else if (s ~ /trunc|q15/) { sub(/relaxed_trunc/, "trunc_sat", s); sub(/relaxed_q15mulr/, "q15mulr_sat", s) }
		else sub(/relaxed_/, "", s)
	}
	print "    " s
}
# what plain has for those that are no op by themselves. madd rounds twice
function plains(  s, w, i, odds, evens) {
	for (w = 32; w <= 64; w += 32) {
		s = w == 32 ? "f32x4" : "f64x2"
		print "  (func $" s ".relaxed_madd (param v128 v128 v128) (result v128) local.get 0 local.get 1 " s ".mul local.get 2 " s ".add)"
		print "  (func $" s ".relaxed_nmadd (param v128 v128 v128) (result v128) local.get 0 " s ".neg local.get 1 " s ".mul local.get 2 " s ".add)"
	}
	for (i = 0; i < 32; i += 4) { evens = evens " " i " " i + 1; odds = odds " " i + 2 " " i + 3 }
	print "  (func $i16x8.relaxed_dot_i8x16_i7x16_s (param v128 v128) (result v128) (local v128 v128)"
	print "    local.get 0 local.get 1 i16x8.extmul_low_i8x16_s local.tee 2 local.get 0 local.get 1 i16x8.extmul_high_i8x16_s local.tee 3 i8x16.shuffle" evens
	print "    local.get 2 local.get 3 i8x16.shuffle" odds " i16x8.add)"
	print "  (func $i32x4.relaxed_dot_i8x16_i7x16_add_s (param v128 v128 v128) (result v128)"
	print "    local.get 0 local.get 1 call $i16x8.relaxed_dot_i8x16_i7x16_s i32x4.extadd_pairwise_i16x8_s local.get 2 i32x4.add)"
}
function hex(  s, i) {
	if (R(3) == 0) return odd[1 + R(nodd)]
	s = "0x"
	for (i = 0; i < 8; i++) s = s substr("0123456789abcdef", 1 + R(16), 1)
	return s
}
function const128(  x) {
	if (R(12) == 0) return "v128.const i64x2 0 0"
	x = hex() " " hex()
	return "v128.const i32x4 " x " " (R(12) ? hex() " " hex() : x)
}
# a value from no op: t is v, i or l for v128, i32 or i64
function leaf(t) {
	if (t == "v") o(R(4) == 0 ? const128() : R(3) == 0 ? "global.get $g" R(2) : "local.get $v" R(4))
	else if (t == "i") o(R(2) ? "local.get $i" R(2) : "i32.const " hex())
	else o(R(2) ? "local.get $l" : "i64.const " hex())
}
# an address in the first 1 KiB
function addr(d) { gen("i", d); o("i32.const 0x3f0"); o("i32.and") }
# op s, that takes types a. A NaN's bits can be any, so a lane with one is made 0
function op(s, a, d,  i) {
	for (i = 1; i <= length(a); i++) gen(substr(a, i, 1), d - 1)
	o(s)
	if (s ~ /\.(eq|ne|lt|gt|le|ge)$/) return
	if (s ~ /^f32/) o("call $n32")
	if (s ~ /^f64/) o("call $n64")
}
# a value of type t, from ops d deep at most
function gen(t, d,   k, w) {
	if (d <= 0 || R(6) == 0) { leaf(t); return }
	k = R(24)
	w = R(4)
	if (t == "l") op("i64x2.extract_lane " R(2), "v", d)
	else if (t == "i") {
		if (k < 4) op("i32.add", "ii", d)
		else if (k < 8) op(test[1 + R(ntest)], "v", d)
		else if (k < 12) op("i8x16.extract_lane_" (R(2) ? "s " : "u ") R(16), "v", d)
		else if (k < 16) op("i16x8.extract_lane_" (R(2) ? "s " : "u ") R(8), "v", d)
		else if (k < 18) op("i32x4.extract_lane " R(4), "v", d)
		else if (k < 20) op("i32.lt_s", "ii", d)
		else { addr(d - 1); o("i32.load offset=" R(64)) }
	}
	else if (k < 11) op(two[1 + R(ntwo)], "vv", d)
	else if (k < 14) op(one[1 + R(none)], "v", d)
	else if (k < 16) op(shape[w] "." shift[1 + R(3)], "vi", d)
	else if (k == 16) op(three[1 + R(nthree)], "vvv", d)
	else if (k == 17) op(shuffle(R(4)), "vv", d)
	else if (k == 18) op(shape[w] ".replace_lane " R(lanes[w]), w == 3 ? "vl" : "vi", d)
	else if (k == 19) op(shape[w] ".splat", w == 3 ? "l" : "i", d)
	else if (k == 20) { addr(d - 1); o(load[1 + R(nload)] " offset=" R(70)) }
	else if (k == 21) { addr(d - 1); gen("v", d - 1); o("v128.load" 8 * 2 ^ w "_lane offset=" R(70) " " R(lanes[w])) }
	else if (k == 22) op("select", "vvi", d)
	else { gen("v", d - 1); o("local.tee $v" R(4)) }
}
# lanes of the first, the second, or both
function shuffle(k,   s, i) {
	s = "i8x16.shuffle"
	for (i = 0; i < 16; i++) s = s " " (k == 0 ? R(16) : k == 1 ? 16 + R(16) : R(32))
	return s
}
# sets locals to what's on the stack, the top one first
function sets(s,   a, i, n) { n = split(s, a, " "); for (i = 1; i <= n; i++) o("local.set $" a[i]) }
function stat(d,   k, w) {
	k = R(9)
	if (k < 3) { gen("v", d); sets("v" R(4)) }
	else if (k == 3) { gen("i", d); sets("i" R(2)) }
	else if (k == 4) { gen("v", d); o("global.set $g" R(2)) }
	else if (k == 5) {
		addr(1); gen("v", d); w = R(5)
		o(w == 4 ? "v128.store offset=" R(70) : "v128.store" 8 * 2 ^ w "_lane offset=" R(70) " " R(lanes[w]))
	}
	else if (k == 6) {
		# a br that has to move values
		o("block (result v128 i32 v128)")
		gen("v", 1); gen("i", 1); gen("v", d); gen("i", 1); gen("v", 1)
		gen("i", 1); o("br_if 0")
		sets("v0 i0 v1 i1 v2")
		gen("v", 1); gen("i", 1); gen("v", 1)
		o("end")
		sets("v3 i0 v" R(4))
	}
	else if (k == 7) {
		gen("i", 1); o("if (result v128)"); gen("v", d); o("else"); gen("v", d); o("end")
		sets("v" R(4))
	}
	else { gen("v", d); gen("i", 1); gen("v", d); o("call $swap"); sets("v" R(4) " i" R(2) " v" R(4)) }
}
# starts a func: its locals are of mixed sizes, so slots aren't what the locals' numbers are
# There's another, hN, that gives a hash of what fN does & of what's in memory then, for who can't have a v128
function start(results,   i, n, t) {
	n = split(results, t, " ")
	print "  (func (export \"h" nf "\") (result i64)"
	for (i = 1; i <= n; i++) o("(local $r" i " " t[i] ")")
	o("call $f" nf)
	for (i = n; i > 0; i--) o("local.set $r" i)
	for (i = 1; i <= n; i++) o("i32.const " 4096 + i * 16 " local.get $r" i " " t[i] ".store")
	o("call $hash)")
	print "  (func $f" nf " (export \"f" nf++ "\") (result " results ")"
	o("(local $i0 i32) (local $v0 v128) (local $l i64) (local $v1 v128) (local $i1 i32) (local $v2 v128) (local $v3 v128)")
	for (i = 0; i < 3; i++) { o(const128()); sets("v" i) }
	o("i32.const " hex()); sets("i0")
	o("i64.const " hex()); sets("l")
}
function single(s, a, t) {
	start("v128 " (t ? t : "v128") " v128")
	gen("v", 1)
	op(s, a, 1 + R(2))
	gen("v", 1)
	print "  )"
}
# adds ops to list, each s with @ replaced by a word of names
function add(s, names,   a, i, n, t) {
	n = split(names, a, " ")
	for (i = 1; i <= n; i++) { t = s; sub(/@/, a[i], t); list = list " " t }
}
BEGIN {
	srand(seed)
	nf = 0
	nodd = split("0 1 0xffffffff 0x80000000 0x7fffffff 0x7fc00000 0x3f800000 0xbf800000 0x4f000000 0xcf000000 0x4f800000 0x7f800000" \
		" 0xff800000 0x80008000 0x7fff7fff 0x80808080 0x7f7f7f7f 0x41dfffff 0x43300000 0x3fc00000 0x00ff00ff 0x0fffffff 7 31 33", odd, " ")
	split("i16x8 i32x4 i64x2", shape, " "); shape[0] = "i8x16"
	split("8 4 2", lanes, " "); lanes[0] = 16
	split("shl shr_s shr_u", shift, " ")

	add("v128.@", "and andnot or xor")
	add("i8x16.@", "swizzle relaxed_swizzle narrow_i16x8_s narrow_i16x8_u avgr_u")
	add("i16x8.@", "narrow_i32x4_s narrow_i32x4_u q15mulr_sat_s avgr_u mul relaxed_q15mulr_s relaxed_dot_i8x16_i7x16_s")
	add("i32x4.@", "dot_i16x8_s mul")
	add("i64x2.@", "mul")
	for (w = 0; w < 4; w++) {
		add(shape[w] ".@", "eq ne lt_s gt_s le_s ge_s add sub")
		if (w < 3) add(shape[w] ".@", "lt_u gt_u le_u ge_u min_s min_u max_s max_u")
		if (w < 2) add(shape[w] ".@", "add_sat_s add_sat_u sub_sat_s sub_sat_u")
		if (w) add(shape[w] ".extmul_@", "low_" shape[w - 1] "_s high_" shape[w - 1] "_s low_" shape[w - 1] "_u high_" shape[w - 1] "_u")
	}
	fl = "eq ne lt gt le ge add sub mul div min max pmin pmax relaxed_min relaxed_max"
	add("f32x4.@", fl)
	add("f64x2.@", fl)
	ntwo = split(list, two, " ")

	list = "v128.not i8x16.popcnt"
	add("i16x8.extadd_pairwise_i8x16_@", "s u")
	add("i32x4.extadd_pairwise_i16x8_@", "s u")
	add("i32x4.@", "trunc_sat_f32x4_s trunc_sat_f32x4_u trunc_sat_f64x2_s_zero trunc_sat_f64x2_u_zero")
	add("i32x4.relaxed_trunc_@", "f32x4_s f32x4_u f64x2_s_zero f64x2_u_zero")
	fl = "abs neg sqrt ceil floor trunc nearest"
	add("f32x4.@", fl " demote_f64x2_zero convert_i32x4_s convert_i32x4_u")
	add("f64x2.@", fl " promote_low_f32x4 convert_low_i32x4_s convert_low_i32x4_u")
	for (w = 0; w < 4; w++) {
		add(shape[w] ".@", "abs neg")
		if (w) add(shape[w] ".extend_@", "low_" shape[w - 1] "_s high_" shape[w - 1] "_s low_" shape[w - 1] "_u high_" shape[w - 1] "_u")
	}
	none = split(list, one, " ")

	list = "v128.bitselect i32x4.relaxed_dot_i8x16_i7x16_add_s"
	add("f32x4.@", "relaxed_madd relaxed_nmadd")
	add("f64x2.@", "relaxed_madd relaxed_nmadd")
	for (w = 0; w < 4; w++) add(shape[w] ".@", "relaxed_laneselect")
	nthree = split(list, three, " ")

	list = "v128.any_true"
	for (w = 0; w < 4; w++) add(shape[w] ".@", "all_true bitmask")
	ntest = split(list, test, " ")

	list = "v128.load"
	add("v128.load@", "8x8_s 8x8_u 16x4_s 16x4_u 32x2_s 32x2_u 8_splat 16_splat 32_splat 64_splat 32_zero 64_zero")
	nload = split(list, load, " ")

	# globals of mixed sizes, for the same reason
	print "(module"
	print "  (memory (export \"m\") 1)"
	print "  (global $a (mut i32) (i32.const 3)) (global $g0 (mut v128) (" const128() "))"
	print "  (global $b (mut i32) (i32.const 9)) (global $g1 (mut v128) (" const128() "))"
	print "  (func $n32 (param v128) (result v128) local.get 0 local.get 0 local.get 0 f32x4.eq v128.and)"
	print "  (func $n64 (param v128) (result v128) local.get 0 local.get 0 local.get 0 f64x2.eq v128.and)"
	print "  (func $hash (result i64) (local $h i64) (local $p i32)"
	o("loop local.get $h local.get $p i64.load i64.xor i64.const 0x100000001b3 i64.mul i64.const 29 i64.rotl local.set $h")
	o("local.get $p i32.const 8 i32.add local.tee $p i32.const 4352 i32.lt_u br_if 0 end local.get $h)")
	print "  (func $swap (param v128 i32 v128) (result v128 i32 v128) (local i32 v128)"
	o("local.get 2 local.set 4 local.get 1 local.set 3 local.get 4 local.get 3 local.get 0")
	o("global.get $b i32.const 1 i32.add global.set $b)")

	for (i = 1; i <= ntwo; i++) single(two[i], "vv")
	for (i = 1; i <= none; i++) single(one[i], "v")
	for (i = 1; i <= nthree; i++) single(three[i], "vvv")
	for (i = 1; i <= ntest; i++) single(test[i], "v", "i32")
	for (i = 0; i < 4; i++) single(shuffle(i), "vv")
	for (w = 0; w < 4; w++) {
		for (i = 1; i <= 3; i++) single(shape[w] "." shift[i], "vi")
		single(shape[w] ".splat", w == 3 ? "l" : "i")
		single(shape[w] ".replace_lane " R(lanes[w]), w == 3 ? "vl" : "vi")
	}
	for (f = 0; f < 60; f++) {
		start("i32 v128 i64 v128 v128 i32 v128 i32")
		for (s = R(5); s >= 0; s--) stat(3)
		gen("i", 1); gen("v", 2); gen("l", 2); gen("v", 3); gen("v", 0); gen("i", 2); gen("v", 0); o("global.get $b")
		print "  )"
	}
	if (plain) plains()
	print ")"
}
