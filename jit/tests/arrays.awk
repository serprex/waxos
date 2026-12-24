# Makes a module that tries array.new_default & array.copy with each size of item, all short lengths & what's around where compiled code
# leaves them to the runtime. As gc.awk's, its funcs f0, f1 & on give a hash, or trap
#   awk -f jit/tests/arrays.awk
function func_(s) { printf "  (func (export \"f%d\") (result i64) (local $a (ref null $t%s)) (local $b (ref null $t%s)) (local $c (ref null $t%s)) (local $n i32) (local $i i32) (local $j i32) (local $h i64)\n", nf++, s, s, s }
# the item for number $x on the stack
function item(s) { return s == "i64" ? "i64.extend_i32_u i64.const 0x0101010101010101 i64.mul" : s == "v128" ? "i8x16.splat" : s == "ref" ? "ref.i31" : s == "f32" ? "f32.convert_i32_u" : "" }
function get(s) { return "array.get" (s == "i8" || s == "i16" ? "_u" : "") " $t" s }
# an item as an i64
function num(s) {
	return s == "i64" ? "" : s == "v128" ? "local.tee $v i64x2.extract_lane 0 local.get $v i64x2.extract_lane 1 i64.const 3 i64.mul i64.add" :
		s == "ref" ? "ref.cast i31ref call $of" : s == "f32" ? "i32.trunc_f32_u i64.extend_i32_u" : "i64.extend_i32_u"
}
function trap(s, body) { func_(s); print "    i32.const 9 array.new_default $t" s " local.set $a i32.const 12 array.new_default $t" s " local.set $b " body " i64.const 1)" }
BEGIN {
	n = split("i8 i16 i32 i64 f32 v128 ref", t, " ")
	print "(module\n  (memory (export \"m\") 1)"
	for (k = 1; k <= n; k++) print "  (type $t" t[k] " (array (mut " (t[k] == "ref" ? "anyref" : t[k]) ")))"
	print "  (func $of (param $r i31ref) (result i64) local.get $r ref.is_null if (result i64) i64.const 77 else local.get $r i31.get_u i64.extend_i32_u end)"
	for (k = 1; k <= n; k++) {
		s = t[k]
		T = "$t" s
		# the hash of an array, its length too
		print "  (func $hash" s " (param $a (ref null " T ")) (param $h i64) (result i64) (local $i i32) (local $v v128)"
		print "    block $e loop $l local.get $i local.get $a array.len i32.ge_u br_if $e"
		print "      local.get $h i64.const 31 i64.mul local.get $a local.get $i " get(s) " " num(s) " i64.add i64.const 1 i64.add local.set $h"
		print "      local.get $i i32.const 1 i32.add local.set $i br $l end end local.get $h i64.const 7 i64.rotl local.get $a array.len i64.extend_i32_u i64.add)"
		# one of $n items, that start with $x & go up
		print "  (func $make" s " (param $n i32) (param $x i32) (result (ref " T ")) (local $a (ref null " T ")) (local $i i32)"
		print "    local.get $n array.new_default " T " local.set $a"
		print "    block $e loop $l local.get $i local.get $n i32.ge_u br_if $e"
		print "      local.get $a local.get $i local.get $i local.get $x i32.add i32.const 127 i32.and " item(s) " array.set " T
		print "      local.get $i i32.const 1 i32.add local.set $i br $l end end local.get $a ref.as_non_null)"

		# every length to 140, from a few places to a few others, in arrays that are just long enough & longer
		for (d = 0; d < 4; d++) {
			func_(s)
			print "    loop $l"
			print "      local.get $n i32.const " d " i32.add i32.const 5 call $make" s " local.set $a"
			print "      local.get $n i32.const " (d * 3 % 4 * 2 + 1) " i32.add i32.const 60 call $make" s " local.set $b"
			print "      local.get $a i32.const " d " local.get $b i32.const " (d * 3 % 4) " local.get $n array.copy " T " " T
			print "      local.get $a local.get $h call $hash" s " local.set $h local.get $b local.get $h call $hash" s " local.set $h"
			# & in one array, up & down
			print "      local.get $b i32.const 1 local.get $b i32.const 0 local.get $n array.copy " T " " T " local.get $b local.get $h call $hash" s " local.set $h"
			print "      local.get $b i32.const 0 local.get $b i32.const 1 local.get $n array.copy " T " " T " local.get $b local.get $h call $hash" s " local.set $h"
			print "      local.get $n i32.const 1 i32.add local.tee $n i32.const 140 i32.lt_u br_if $l end local.get $h)"
		}
		# long ones
		func_(s)
		print "    i32.const 3000 i32.const 1 call $make" s " local.set $a i32.const 3000 i32.const 9 call $make" s " local.set $b"
		print "    local.get $a i32.const 7 local.get $b i32.const 100 i32.const 2900 array.copy " T " " T " local.get $a i64.const 1 call $hash" s ")"
		# new ones where dead ones were have to be 0, & none may be in another: $c stays while $a & $b are made next to it
		# A large one now & then has the heap collected
		func_(s)
		print "    loop $l"
		print "      local.get $i i32.const 70 i32.rem_u local.set $n"
		print "      local.get $n i32.const 3 call $make" s " local.set $c"
		print "      local.get $n array.new_default " T " local.tee $a local.get $h call $hash" s " local.set $h"
		print "      local.get $n i32.const 1 i32.add i32.const 90 call $make" s " local.set $b"
		print "      local.get $c local.get $h call $hash" s " local.set $h local.get $a local.get $h call $hash" s " local.set $h"
		print "      local.get $i i32.const 63 i32.and i32.eqz if i32.const 30000 array.new_default $ti64 drop end"
		print "      local.get $i i32.const 1 i32.add local.tee $i i32.const 6000 i32.lt_u br_if $l end local.get $h)"
		C = "array.copy " T " " T
		trap(s, "local.get $a i32.const 0 local.get $b i32.const 0 i32.const 10 " C)
		trap(s, "local.get $b i32.const 0 local.get $a i32.const 1 i32.const 9 " C)
		trap(s, "local.get $a i32.const 10 local.get $b i32.const 0 i32.const 0 " C)
		trap(s, "local.get $a i32.const 9 local.get $b i32.const 12 i32.const 0 " C)
		trap(s, "local.get $a i32.const -1 local.get $b i32.const 0 i32.const 2 " C)
		trap(s, "local.get $a i32.const 1 local.get $b i32.const 1 i32.const -1 " C)
		trap(s, "local.get $c i32.const 0 local.get $b i32.const 0 i32.const 0 " C)
		trap(s, "local.get $a i32.const 0 local.get $c i32.const 0 i32.const 0 " C)
		trap(s, "i32.const -1 array.new_default " T " local.set $a")
		trap(s, "i32.const 0x7fffffff array.new_default " T " local.set $a")
	}
	print ")"
}
