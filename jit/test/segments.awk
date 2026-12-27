# Writes a test, as the spec's are, for how jit/wasm/ cuts funcs up:
# - as many jumps as take one more byte to count, both ways, with a call & a loop between, so that the last ones are used
# - many bytes that look like jumps, in numbers
BEGIN {
	print "(module"
	print "  (func $one (param i32) (result i32) (i32.add (local.get 0) (i32.const 1)))"
	for (n = 122; n <= 130; n++) f(n)
	for (n = 16378; n <= 16386; n++) f(n)
	# 0x0b is the op end
	print "  (func (export \"bytes\") (param f64) (result f64)"
	for (i = 0; i < 9000; i++) print "    (local.set 0 (f64.max (local.get 0) (f64.const 0x1.b0b0b0b0b0b0bp-847)))"
	print "    (local.get 0))"
	print "  (func (export \"long\") (result i64) (i64.add (i64.const -9223372036854775808) (i64.const 0x0b0b0b0b0b0b0b0b))))"
	for (n = 122; n <= 130; n++) t(n)
	for (n = 16378; n <= 16386; n++) t(n)
	print "(assert_return (invoke \"bytes\" (f64.const 0)) (f64.const 0x1.b0b0b0b0b0b0bp-847))"
	print "(assert_return (invoke \"long\") (i64.const -8427630135635932405))"
}
# adds 1 for each of n ifs, then does it again as often as the second param says
function f(n,  i) {
	print "  (func (export \"n" n "\") (param i32 i32) (result i32) (local i32)"
	print "    (loop $l"
	for (i = 0; i < n; i++) print "      (if (local.get 0) (then (local.set 2 (i32.add (local.get 2) (i32.const 1)))))"
	print "      (local.set 1 (i32.sub (call $one (local.get 1)) (i32.const 2)))"
	print "      (br_if $l (local.get 1)))"
	print "    (local.get 2))"
}
function t(n) {
	print "(assert_return (invoke \"n" n "\" (i32.const 1) (i32.const 3)) (i32.const " 3 * n "))"
	print "(assert_return (invoke \"n" n "\" (i32.const 0) (i32.const 3)) (i32.const 0))"
}
