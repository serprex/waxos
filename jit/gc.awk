# Writes a module with random funcs that use structs, arrays, casts, exceptions & tail calls, as text, for interp/examples/same.rs
#   awk -v seed=N -f gc.awk
# Each type has a letter: i l f d v are numbers & v128, k h the 8 & 16 bit fields, a b c structs, each a subtype of the one before,
# K H I L V R A arrays, y anyref, F a func's ref, x exnref, e externref
function R(n) { return int(rand() * n) }
function o(s) { print "    " s }
function pick(s) { return substr(s, 1 + R(length(s)), 1) }
function int32() { return R(3) ? R(200) - 100 : R(2) ? int(rand() * 4294967296) : "0x80000000" }
function const(t) {
	if (t == "i") o("i32.const " int32())
	else if (t == "l") o("i64.const " int32() (R(2) ? "" : R(99) + 100))
	else if (t == "f") o("f32.const " R(1000) / 8)
	else if (t == "d") o("f64.const " R(1000) / 8)
	else o("v128.const i32x4 " int32() " " int32() " " int32() " " int32())
}
function isnum(t) { return index("ilfdv", t) }
# what an op takes for a field of type t
function wide(t) { return t == "k" || t == "h" ? "i" : t }
function get(t) { return t == "k" || t == "h" ? (R(2) ? "get_s" : "get_u") : "get" }
# puts a value of type t that's never null
function nonnull(t, d,   n) {
	if (isnum(t)) gen(t, d)
	else if (t == "y") { if (R(3)) nonnull(pick("abcKHILVRA"), d); else { gen("i", d - 1); o("ref.i31") } }
	else if (t == "F") o("ref.func $g" R(nf))
	else if (t == "e") { nonnull("y", d); o("extern.convert_any") }
	else if (index("abc", t)) {
		if (dflt[t] && (d <= 0 || R(5) == 0)) o("struct.new_default " name[t])
		else {
			for (n = 0; n < nfield[t]; n++) gen(wide(field[t, n]), d - 1)
			o("struct.new " name[t])
		}
	}
	# all have 4 or more elements
	else if ((n = R(6)) == 0 && t != "R" && t != "A") { o("i32.const " R(9) " i32.const " 4 + R(20)); o("array.new_data " name[t] " $bytes") }
	else if (n == 0) { o("i32.const " R(3) " i32.const " 4 + R(3)); o("array.new_elem " name[t] (t == "A" ? " $as" : " $anys")) }
	else if (n == 1 && d > 0) {
		n = 4 + R(9)
		array_fixed(t, n)
	}
	else {
		if (n < 4) gen(wide(elem[t]), d - 1)
		if (R(3)) o("i32.const " 4 + R(R(8) ? 40 : 6000))
		else { gen("i", d - 1); o("i32.const 63 i32.and i32.const 4 i32.add") }
		o((n < 4 ? "array.new " : "array.new_default ") name[t])
	}
}
function array_fixed(t, n,   i) {
	for (i = 0; i < n; i++) gen(wide(elem[t]), 0)
	o("array.new_fixed " name[t] " " n)
}
# the same, from one that may be null
function some(t, d,   l) {
	if (R(4) == 0) { nonnull(t, d); return }
	if (R(50) == 0) { gen(t, d); if (R(3) == 0) o("ref.as_non_null"); return }
	l = "$l" nl++
	if (R(3)) {
		o("block " l " (result (ref " heap[t] "))")
		gen(t, d)
		o("br_on_non_null " l)
	} else {
		o("block " l " (result (ref " heap[t] ")) block $n" l)
		gen(t, d)
		o("br_on_null $n" l " br " l " end")
	}
	nonnull(t, 0)
	o("end")
}
# an index any array has
function place(d) { gen("i", d); if (R(150)) o("i32.const 3 i32.and") }
function args(d) { gen("i", d); gen("l", d); gen("a", d) }
function bigargs(d,   i) { for (i = 1; i <= length(big); i++) gen(substr(big, i, 1), i % 4 ? 0 : d) }
function call(d, tail,   k) {
	k = R(5)
	if (k == 4) { bigargs(d); o(tail "call $big" R(2)); return }
	args(d)
	if (k == 0) o(tail "call $g" R(nf))
	else if (k == 1) { some("F", d); o(tail "call_ref $fn") }
	else if (k == 2) { gen("i", d); o("i32.const 7 i32.and"); o(tail "call_indirect $fs (type $fn)") }
	else { gen("i", d); o("i32.const 7 i32.and"); o(tail "call_indirect $any (type $fn)") }
}
# a value of type t out of a struct or array. 0 if none has it
function inside(t, d,   k, n, i, at) {
	n = 0
	for (k = 1; k <= 3; k++) for (i = 0; i < nfield[substr("abc", k, 1)]; i++)
		if (wide(field[substr("abc", k, 1), i]) == t) at[n++] = substr("abc", k, 1) i
	for (k = 1; k <= 7; k++) if (wide(elem[substr("KHILVRA", k, 1)]) == t) { at[n++] = substr("KHILVRA", k, 1); at[n++] = substr("KHILVRA", k, 1) }
	if (!n) return 0
	k = at[R(n)]
	i = substr(k, 2)
	k = substr(k, 1, 1)
	some(k, d - 1)
	if (i != "") o("struct." get(field[k, i]) " " name[k] " " i)
	else { place(d - 1); o("array." get(elem[k]) " " name[k]) }
	return 1
}
# has a value of type t come out of a try, with what may throw in it
function try(t, d,   l, r, c, k) {
	l = nl++
	r = "(result " type[t] ")"
	o("block $o" l " " r " block $p" l " (result i32) block $q" l " (result i64 " type["a"] " exnref) block $r" l " (result exnref) block $s" l)
	c = ""
	if (R(3)) c = c " (catch $t0 $p" l ")"
	if (R(3)) c = c " (catch_ref $t1 $q" l ")"
	if (R(3) == 0) c = c " (catch_all $s" l ")"
	else if (R(4)) c = c " (catch_all_ref $r" l ")"
	# one value under it, & one it takes
	k = R(4) == 0 ? pick("ilfdvabcKHILVRAyF") : ""
	if (k) { gen(k, 1); gen(k, 1); o("try_table (param " type[k] ") " r c " local.set $" k R(2)) }
	else o("try_table " r c)
	if (R(2)) stat(d - 1)
	if (R(3) == 0) throws(d - 1)
	gen(t, d - 1)
	if (R(3) == 0) { gen("i", 1); o("br_if 0"); if (R(2)) { o("drop"); gen(t, d - 1) } }
	o("end")
	if (k) o("local.set $" (t == "e" ? "e0" : t 0) " local.set $" k 1 " local.get $" (t == "e" ? "e0" : t 0))
	o("br $o" l " end")
	gen(t, 0); o("br $o" l " end")
	o("local.set $x" R(2)); gen(t, d - 1); o("br $o" l " end")
	o("local.set $x" R(2) " local.set $a" R(2) " local.set $l" R(2)); gen(t, 0); o("br $o" l " end")
	o("local.set $i" R(2)); gen(t, d - 1); o("end")
}
function throws(d,   k) {
	gen("i", d); o("i32.const " 1 + R(3) " i32.and if")
	k = R(4)
	if (k == 0) { gen("i", d); o("throw $t0") }
	else if (k == 1) { gen("l", d); gen("a", d); o("throw $t1") }
	else if (k == 2) { gen("v", d); gen("i", d); o("throw $t2") }
	else {
		o("block $n" ++nl " local.get $x" R(2) " br_on_null $n" nl " throw_ref end")
	}
	o("end")
}
# what's caught goes back to a loop's start
function again(d,   l, n) {
	l = "$l" nl++
	n = "$n" loops++
	o("i32.const " 2 + R(4) " local.set " n " i32.const 1")
	gen("a", d)
	o("loop " l " (param i32 " type["a"] ") local.set $a" R(2) " local.set $i" R(2))
	o("local.get " n " i32.const 1 i32.sub local.tee " n " if")
	gen("i", d); gen("a", d)
	o("try_table (catch $t3 " l ")")
	stat(d - 1)
	gen("i", d); o("i32.const " R(3) " i32.and if"); gen("i", d); gen("a", d); o("throw $t3 end end drop drop end end")
	loops--
}
function addr(d) { gen("i", d); o("i32.const 0xff8 i32.and") }
# anyref to a ref of type t, or something else if it isn't one
function cast(t, d,   l) {
	l = nl++
	if (R(5) == 0) {
		o("block $o" l " (result (ref " heap[t] "))")
		eq_(d)
		o("br_on_cast $o" l " eqref (ref " heap[t] ") drop")
		nonnull(t, 0)
		o("end")
		return
	}
	if (R(60) == 0) { gen("y", d); o("ref.cast (ref null " heap[t] ")"); return }
	if (R(2)) {
		o("block $o" l " (result (ref " heap[t] "))")
		gen("y", d)
		o("br_on_cast $o" l " anyref (ref " heap[t] ") drop")
		nonnull(t, 0)
		o("end")
	} else {
		o("block $o" l " (result (ref null " heap[t] ")) block $p" l " (result anyref)")
		gen("y", d)
		o("br_on_cast_fail $p" l " anyref (ref null " heap[t] ") br $o" l " end drop")
		gen(t, 0)
		o("end")
	}
}
function leaf(t) {
	if (isnum(t)) { if (R(2)) o("local.get $" t R(2)); else const(t) }
	else if (R(6) == 0) o("ref.null " (t == "x" ? "exn" : heap[t]))
	else if (t != "x" && t != "e" && R(3) == 0) o("global.get $" t)
	else if (t == "e") o("local.get $y" R(2) " extern.convert_any")
	else o("local.get $" t R(2))
}
# a value of type t, from ops d deep at most
function gen(t, d,   k, l) {
	if (d <= 0 || t == "x" || R(7) == 0) { leaf(t); return }
	k = R(20)
	if (k < 6 && inside(t, d)) return
	if (k == 6) { gen(t, d - 1); gen(t, d - 1); gen("i", d - 1); o(isnum(t) ? "select" : "select (result " type[t] ")"); return }
	if (k == 7) { gen("i", d - 1); o("if (result " type[t] ")"); gen(t, d - 1); o("else"); gen(t, d - 1); o("end"); return }
	if (k == 8) { try(t, d); return }
	if (k == 9) { gen(t, d - 1); o("local.tee $" (t == "e" ? "e0" : t R(2))); return }
	if (k == 10) {
		l = "$l" nl++
		o("block " l " (result i32 " type[t] ")"); gen("i", d - 1); gen(t, d - 1); gen("i", d - 1); o("br_if " l); gen("i", 0); gen(t, 0)
		o("br " l " end local.set $" (t == "e" ? "e0" : t 0) " local.set $i" R(2) " local.get $" (t == "e" ? "e0" : t 0))
		return
	}
	if (t == "i") {
		if (k == 11) { gen(R(3) ? "y" : pick("abKRAFe"), d - 1); o("ref.is_null") }
		else if (k < 14) {
			if (R(6) == 0) { gen("F", d - 1); o("ref.test (ref " (R(2) ? "$fn" : "$bigfn") ")") }
			else { gen("y", d - 1); o("ref.test (ref " (R(2) ? "null " : "") casts[1 + R(ncasts)] ")") }
		}
		else if (k == 14) { eq(pick("yabKRA"), d - 1); eq(pick("yabcR"), d - 1); o("ref.eq") }
		else if (k == 15) { some(pick("KHILVRA"), d - 1); o("array.len") }
		else if (k == 16) {
			l = "$l" nl++
			o("block " l " (result i31ref)"); gen("y", d - 1); o("br_on_cast " l " anyref (ref i31) drop i32.const " R(99) " ref.i31 end")
			o(R(2) ? "i31.get_s" : "i31.get_u")
		}
		else if (k == 17 && R(2)) { addr(d - 1); o("i32.load offset=512") }
		else if (k == 17) { gen("l", d - 1); o("i32.wrap_i64") }
		else { gen("i", d - 1); gen("i", d - 1); o(R(2) ? "i32.add" : R(2) ? "i32.xor" : "i32.lt_s") }
	}
	else if (t == "l") {
		if (k < 13) call(d - 1, "")
		else if (k == 13) { addr(d - 1); o("i64.load offset=512") }
		else if (k == 14) { gen("d", d - 1); o("i64.reinterpret_f64") }
		else if (k == 15) { gen("v", d - 1); o("i64x2.extract_lane " R(2)) }
		else if (k == 16) { gen("i", d - 1); o("i64.extend_i32_s") }
		else { gen("l", d - 1); gen("l", d - 1); o(R(2) ? "i64.add" : "i64.xor") }
	}
	else if (t == "v" && k < 15) { gen("v", d - 1); gen("v", d - 1); o("i32x4.add") }
	else if (isnum(t)) leaf(t)
	else if (t == "e") { gen("y", d - 1); o("extern.convert_any") }
	else if (t == "F") {
		if (k < 14) { gen("i", d - 1); o("i32.const 7 i32.and table.get $fs") }
		else nonnull(t, d - 1)
	}
	else if (t == "y") {
		if (k == 11) { gen("e", d - 1); o("any.convert_extern") }
		else if (k < 14) { gen("i", d - 1); o("ref.i31") }
		else if (k == 14) { gen("i", d - 1); o("i32.const 7 i32.and table.get $ys") }
		else gen(pick("abcKHILVRA"), d - 1)
	}
	else if (k < 14) cast(t, d - 1)
	else if (k < 16 && t == "a") gen(pick("bc"), d - 1)
	else if (k < 16 && t == "b") gen("c", d - 1)
	else nonnull(t, d - 1)
}
# only eqref can be compared, & anyref could hold a host's
function eq_(d) { eq(pick("yabcKHILVRA"), d) }
function eq(t, d,   l) {
	l = "$l" nl++
	o("block " l " (result eqref) block $n" l " (result anyref)")
	gen(t, d)
	o("br_on_cast_fail $n" l " anyref eqref br " l " end drop ref.null eq end")
}
function changeable(t,   i, n, at) {
	n = 0
	for (i = 0; i < nfield[t]; i++) if (mut[t, i]) at[n++] = i
	return at[R(n)]
}
function stat(d,   k, t, u, l) {
	k = R(20)
	if (k == 17 && loops < 2) again(d - 1)
	else if (k > 17) { addr(d - 1); gen("l", d); o("i64.store offset=512") }
	else if (k < 3) { t = pick("ilfdvabcKHILVRAyFi"); gen(t, d); o("local.set $" t R(2)) }
	else if (k < 5) { t = pick("abcKHILVRAyF"); gen(t, d); o("global.set $" t) }
	else if (k < 7) { t = pick("abc"); some(t, d); k = changeable(t); gen(wide(field[t, k]), d); o("struct.set " name[t] " " k) }
	else if (k < 9) { t = pick("KHILVRA"); some(t, d); place(d); gen(wide(elem[t]), d); o("array.set " name[t]) }
	else if (k == 9) { t = pick("KHILVRA"); some(t, d); o("i32.const " R(2)); gen(wide(elem[t]), d); o("i32.const " R(4) " array.fill " name[t]) }
	else if (k == 10) {
		t = u = pick("KHILVRA")
		# an array of a subtype, to one of anyref
		if (t == "R" && R(2)) u = "A"
		some(t, d); o("i32.const " R(2)); some(u, d); o("i32.const " R(2) " i32.const " R(4) " array.copy " name[t] " " name[u])
	}
	else if (k == 11) {
		t = pick("KHILVRA"); some(t, d); o("i32.const " R(2) " i32.const " R(3) " i32.const " R(4))
		if (t == "R" || t == "A") o("array.init_elem " name[t] (t == "A" ? " $as" : " $anys"))
		else o("array.init_data " name[t] " $bytes")
	}
	else if (k == 12 && loops < 2) {
		l = "$n" loops++
		o("i32.const " 2 + R(4) " local.set " l " loop " l)
		stat(d - 1); stat(d - 1)
		o("local.get " l " i32.const 1 i32.sub local.tee " l " br_if " l " end")
		loops--
	}
	else if (k == 13) { gen("i", d); o("if"); stat(d - 1); if (R(2)) { o("else"); stat(d - 1) } o("end") }
	else if (k == 14) throws(d)
	else if (k == 15) {
		if (R(2)) { gen("i", 1); o("i32.const 7 i32.and"); gen("y", d); o("table.set $ys") }
		else { gen("i", 1); o("i32.const 7 i32.and"); nonnull("F", d); o("table.set $fs") }
	}
	else if (R(3)) { gen("i", d); o("i32.const 1 i32.and if"); call(d, "return_"); o("end") }
	else o("call $churn")
}
function fields(t, n,   i, s) {
	for (i = nfield[t]; n-- > 0; i++) {
		field[t, i] = pick("ilfdvkhyabKRFikh")
		mut[t, i] = R(4) > 0
	}
	nfield[t] = i
}
function struct(t, super,   i, s, f) {
	for (i = 0; i < nfield[t]; i++) {
		f = field[t, i]
		f = f == "k" ? "i8" : f == "h" ? "i16" : type[f]
		s = s " (field " (mut[t, i] ? "(mut " f ")" : f) ")"
	}
	print "    (type " name[t] " (sub " super " (struct" s ")))"
}
# subtypes begin with what theirs has
function from(t, u,   i) {
	for (i = 0; i < nfield[u]; i++) { field[t, i] = field[u, i]; mut[t, i] = mut[u, i] }
	nfield[t] = nfield[u]
}
# adds a value of type t on the stack to $h
function mixin(t) {
	if (t == "i") o("i64.extend_i32_u")
	else if (t == "f") o("i32.reinterpret_f32 i64.extend_i32_u")
	else if (t == "d") o("i64.reinterpret_f64")
	else if (t == "v") o("local.tee $v i64x2.extract_lane 0 local.get $v i64x2.extract_lane 1 i64.const 7 i64.mul i64.xor")
	else if (t == "F") o("ref.is_null i64.extend_i32_u")
	else if (!isnum(t)) o("local.get $d i32.const 1 i32.sub call $hash")
	o("local.get $h i64.xor i64.const 0x100000001b3 i64.mul i64.const 29 i64.rotl local.set $h")
}
BEGIN {
	srand(seed)
	nf = 24
	split("i32 i64 f32 f64 v128 anyref exnref externref", a, " ")
	for (i = 1; i <= 8; i++) type[substr("ilfdvyxe", i, 1)] = a[i]
	split("$sa $sb $sc $ak $ah $ai $al $av $ar $aa $fn", a, " ")
	for (i = 1; i <= 11; i++) { t = substr("abcKHILVRAF", i, 1); name[t] = heap[t] = a[i]; type[t] = "(ref null " a[i] ")" }
	heap["y"] = "any"; heap["e"] = "extern"
	split("k h i l v y a", a, " ")
	for (i = 1; i <= 7; i++) elem[substr("KHILVRA", i, 1)] = a[i]
	ncasts = split("$sa $sb $sc $ak $ah $ai $al $av $ar $aa i31 eq struct array none", casts, " ")
	field["a", 0] = "i"; field["a", 1] = "a"; mut["a", 0] = mut["a", 1] = 1; nfield["a"] = 2
	fields("a", R(3)); from("b", "a"); fields("b", R(5)); from("c", "b"); fields("c", R(4) ? R(5) : R(3) ? 15 + R(20) : 150 + R(150))
	dflt["a"] = dflt["b"] = dflt["c"] = 1
	# args that go in registers & on the stack
	for (i = 0; i < 9 + R(9); i++) big = big pick("ilfdvayR")

	print "(module (rec"
	struct("a", ""); struct("b", "$sa"); struct("c", "final $sb")
	split("i8 i16 i32 i64 v128 anyref", a, " ")
	for (i = 1; i <= 6; i++) print "    (type " name[substr("KHILVR", i, 1)] " (array (mut " a[i] ")))"
	print "    (type $aa (array (mut " type["a"] ")))"
	print "    (type $fn (func (param i32 i64 " type["a"] ") (result i64)))"
	s = ""
	for (i = 1; i <= length(big); i++) s = s " " type[substr(big, i, 1)]
	print "    (type $bigfn (func (param" s ") (result i64))))"
	print "  (tag $t0 (param i32)) (tag $t1 (param i64 " type["a"] ")) (tag $t2 (param v128 i32)) (tag $t3 (param i32 " type["a"] "))"
	print "  (memory (export \"m\") 1) (global $fuel (mut i32) (i32.const 0))"
	print "  (table $fs 8 8 (ref $fn) (ref.func $g0)) (table $ys 8 8 anyref) (table $any 8 8 funcref)"
	s = ""
	for (i = 0; i < 8; i++) s = s " $g" R(nf)
	print "  (elem (table $any) (i32.const 0) func" s ")"
	s = ""
	for (i = 0; i < nf; i++) s = s " $g" i
	print "  (elem declare func" s ")"
	s = ""
	for (i = 0; i < 10; i++) s = s (R(3) ? " (item (ref.i31 (i32.const " R(99) ")))" : " (item (struct.new_default " name[pick("abc")] "))")
	print "  (elem $anys anyref" s ")"
	s = ""
	for (i = 0; i < 10; i++) s = s (R(3) ? " (item (struct.new_default " name[pick("abc")] "))" : " (item (ref.null $sa))")
	print "  (elem $as " type["a"] s ")"
	s = ""
	for (i = 0; i < 500; i++) s = s sprintf("\\%02x", R(256))
	print "  (data $bytes \"" s "\")"
	split("a b c K H I L V R A y F", a, " ")
	for (i = 1; i <= 12; i++) print "  (global $" a[i] " (mut " type[a[i]] ") (ref.null " heap[a[i]] "))"

	# makes garbage, with some of it kept a while, so there's a collection now & then
	print "  (func $churn (local $n i32) (local $s " type["a"] ") (local $r " type["R"] ")"
	o("i32.const 64 array.new_default $ar local.set $r")
	o("loop $l")
	o("struct.new_default $sa local.tee $s local.get $n struct.set $sa 0 local.get $s global.get $a struct.set $sa 1")
	o("local.get $n i32.const 63 i32.and i32.eqz if local.get $s global.set $a end")
	o("local.get $r local.get $n i32.const 63 i32.and local.get $s array.set $ar")
	o("local.get $n i32.const 900 i32.and i32.const 10 i32.mul array.new_default $ak drop")
	o("local.get $n i32.const 1 i32.add local.tee $n i32.const 600 i32.lt_u br_if $l end")
	o("local.get $r global.set $R)")

	print "  (func $hash (param $o anyref) (param $d i32) (result i64) (local $h i64) (local $v v128) (local $n i32)"
	for (i = 1; i <= 10; i++) o("(local $" a[i] " " type[a[i]] ")")
	o("local.get $o ref.is_null if i64.const 5 return end local.get $d i32.eqz if i64.const 6 return end")
	split("c b a K H I L V R A", a, " ")
	for (i = 1; i <= 10; i++) {
		t = a[i]
		o("block $no (result anyref) local.get $o br_on_cast_fail $no anyref (ref " name[t] ") local.set $" t " i64.const " i " local.set $h")
		if (i <= 3) for (n = 0; n < nfield[t]; n++) { o("local.get $" t " struct." get(field[t, n]) " " name[t] " " n); mixin(wide(field[t, n])) }
		else {
			o("local.get $" t " array.len"); mixin("i")
			o("loop $l local.get $n local.get $" t " array.len i32.lt_u if local.get $" t " local.get $n array." get(elem[t]) " " name[t]); mixin(wide(elem[t]))
			o("local.get $n i32.const 1 i32.add local.tee $n i32.const " (i < 9 ? 40 : 7) " i32.lt_u br_if $l end end")
		}
		o("local.get $h return end drop")
	}
	o("local.get $o ref.cast i31ref i31.get_s i64.extend_i32_s)")

	split("i l f d v a b c K H I L V R A y F x", a, " ")
	locals = "(local $n0 i32) (local $n1 i32) (local $e0 externref)"
	for (n = 0; n < 2; n++) for (i = 1; i <= 18; i++) if (n || !index("ila", a[i])) locals = locals " (local $" a[i] n " " type[a[i]] ")"
	for (f = 0; f < nf; f++) {
		print "  (func $g" f " (type $fn) (param $i0 i32) (param $l0 i64) (param $a0 " type["a"] ") (result i64) " locals
		o("global.get $fuel i32.const 1 i32.sub global.set $fuel global.get $fuel i32.const 0 i32.lt_s if local.get $l0 return end")
		for (n = 0; n < 2; n++) { nonnull("y", 1); o("local.set $y" n) }
		for (s = R(4); s >= 0; s--) stat(3)
		if (R(4) == 0) { call(2, "return_"); print "  )"; continue }
		gen("l", 4)
		gen("y", 3); o("i32.const 2 call $hash i64.xor)")
	}
	for (f = 0; f < 2; f++) {
		s = ""
		for (i = 1; i <= length(big); i++) s = s " (param " type[substr(big, i, 1)] ")"
		print "  (func $big" f " (type $bigfn)" s " (result i64) (local $h i64) (local $v v128) (local $d i32) i32.const 3 local.set $d"
		for (i = 1; i <= length(big); i++) { o("local.get " i - 1); mixin(substr(big, i, 1)) }
		o("global.get $fuel i32.const 3 i32.and if")
		o("local.get $h i32.wrap_i64 local.get $h global.get $a global.get $F ref.as_non_null return_call_ref $fn end local.get $h)")
	}
	for (f = 0; f < nf; f++) {
		print "  (func (export \"f" f "\") (result i64) (local $h i64) (local $v v128) (local $d i32) i32.const 4 local.set $d"
		o("i32.const 60 global.set $fuel ref.func $g" R(nf) " global.set $F")
		o("i32.const " int32() " i64.const " int32() " global.get $a call $g" f); mixin("l")
		for (i = 1; i <= 11; i++) { o("global.get $" substr("abcKHILVRAy", i, 1)); mixin("y") }
		o("i32.const " f * 8 " local.get $h i64.store local.get $h)")
	}
	print ")"
}
