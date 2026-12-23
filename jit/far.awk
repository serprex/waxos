# Writes a .wast of what the spec's tests have little of, as each kind of CPU does it in another way: constants in ops, large frames &
# offsets, & jumps over more code than one instruction reaches. Most funcs do an op in more than one way & trap when those differ
function both(t, op, c, res) {
	# with a constant 2nd, with one 1st, & neither
	n++
	body = body sprintf("(func $f%d (param $x %s) (local $c %s) (local.set $c (%s.const %s))\n", n, t, t, t, c)
	body = body sprintf("(if (%s.ne (%s.%s (local.get $x) (%s.const %s)) (%s.%s (local.get $x) (local.get $c))) (then unreachable))\n", res, t, op, t, c, t, op)
	body = body sprintf("(if (%s.ne (%s.%s (%s.const %s) (local.get $x)) (%s.%s (local.get $c) (local.get $x))) (then unreachable))\n", res, t, op, t, c, t, op)
	# again with x in a register. Adding what's no constant keeps it there
	body = body sprintf("(if (%s.ne (%s.%s (%s.add (local.get $x) (local.get $c)) (%s.const %s)) (%s.%s (%s.add (local.get $x) (local.get $c)) (local.get $c))) (then unreachable))\n", res, t, op, t, t, c, t, op, t)
	if (cmp) {
		body = body sprintf("(if (i32.ne (if (result i32) (%s.%s (local.get $x) (%s.const %s)) (then (i32.const 1)) (else (i32.const 0))) (%s.%s (local.get $x) (local.get $c))) (then unreachable))\n", t, op, t, c, t, op)
		body = body sprintf("(if (i32.ne (select (i32.const 1) (i32.const 0) (%s.%s (local.get $x) (%s.const %s))) (%s.%s (local.get $x) (local.get $c))) (then unreachable))\n", t, op, t, c, t, op)
		body = body sprintf("(if (i64.ne (select (i64.const 0x123456789abcdef0) (i64.extend_i32_u (local.get 0)) (%s.%s (local.get $x) (%s.const %s))) (if (result i64) (%s.%s (local.get $x) (local.get $c)) (then (i64.const 0x123456789abcdef0)) (else (i64.extend_i32_u (local.get 0))))) (then unreachable))\n", t, op, t, c, t, op)
		if (t == "i64") gsub(/i64.extend_i32_u \(local.get 0\)/, "local.get 0", body)
	}
	body = body ")\n"
	calls[t] = calls[t] sprintf("(call $f%d (local.get 0))", n)
}
function args(t, v,   i, k, a) {
	k = split(v, a, " ")
	for (i = 1; i <= k; i++) tests = tests sprintf("(assert_return (invoke \"%s\" (%s.const %s)))\n", t, t, a[i])
}
BEGIN {
	v32 = "0 1 -1 7 8 31 32 33 255 256 2047 2048 2049 -2047 -2048 -2049 4095 4096 4097 -4095 -4096 -4097 65535 65536 -65536 0x7ffff000 0x7fffffff 0x80000000 0x0ff0 0xf000000f 0x12345678 0xaaaaaaaa"
	v64 = v32 " 63 64 65 0xffffffff 0x100000000 0x7fffffffffffffff 0x8000000000000000 0xffffffff00000000 0x0000fffffff00000 0xff000000000000ff 0x123456789abcdef0 0xffff1234ffffffff 0x7ffffffffffff800 -0x80000001"
	split("i32 i64", ts, " ")
	nops = split("add sub mul and or xor shl shr_s shr_u rotl rotr", ops, " ")
	ncmps = split("eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u", cmps, " ")
	for (i = 1; i <= 2; i++) {
		t = ts[i]
		m = split(i == 1 ? v32 : v64, vs, " ")
		for (j = 1; j <= m; j++) {
			cmp = 0
			for (k = 1; k <= nops; k++) both(t, ops[k], vs[j], t)
			cmp = 1
			for (k = 1; k <= ncmps; k++) both(t, cmps[k], vs[j], "i32")
		}
		printf "(module\n%s(func (export \"%s\") (param %s) %s))\n", body, t, t, calls[t]
		body = ""
		tests = ""
		args(t, i == 1 ? v32 : v64)
		printf "%s", tests
	}

	# the top half of an i32 that was an i64
	print "(module (func (export \"wrap\") (param i64 i64) (result i32) (i32.lt_s (i32.wrap_i64 (i64.add (local.get 0) (local.get 1))) (i32.const 5)))"
	print "(func (export \"wrap_u\") (param i64 i64) (result i64) (i64.extend_i32_u (i32.wrap_i64 (i64.add (local.get 0) (local.get 1)))))"
	print "(func (export \"wrap_eq\") (param i64 i64) (result i32) (i32.eqz (i32.wrap_i64 (i64.add (local.get 0) (local.get 1)))))"
	print "(func (export \"wrap_div\") (param i64 i64) (result i32) (i32.div_u (i32.wrap_i64 (i64.add (local.get 0) (local.get 1))) (i32.const 3)))"
	print "(memory 1) (func (export \"wrap_at\") (param i64 i64) (result i32) (i32.load8_u offset=1 (i32.wrap_i64 (i64.add (local.get 0) (local.get 1))))) (data (i32.const 6) \"\\07\"))"
	print "(assert_return (invoke \"wrap\" (i64.const 0x1ffffffff) (i64.const 0)) (i32.const 1))"
	print "(assert_return (invoke \"wrap\" (i64.const 0xf00000004) (i64.const 1)) (i32.const 0))"
	print "(assert_return (invoke \"wrap_u\" (i64.const 0xf80000004) (i64.const 1)) (i64.const 0x80000005))"
	print "(assert_return (invoke \"wrap_eq\" (i64.const 0xf00000000) (i64.const 0)) (i32.const 1))"
	print "(assert_return (invoke \"wrap_div\" (i64.const 0xffffffff0) (i64.const 9)) (i32.const 1431655763))"
	print "(assert_return (invoke \"wrap_at\" (i64.const 0xf00000000) (i64.const 5)) (i32.const 7))"

	# slots an instruction can't reach, & many locals to set to 0
	print "(module (func $deep (param i32) (result i64) (local i64) (local.set 1 (i64.extend_i32_u (local.get 0))) (if (i32.eqz (local.get 0)) (then (return (i64.const 1)))) (i64.add (local.get 1) (call $deep (i32.sub (local.get 0) (i32.const 1)))))"
	for (i = 1; i <= 3; i++) {
		size = i == 1 ? 300 : i == 2 ? 5000 : 40000
		printf "(func (export \"frame%d\") (param i64) (result i64) (local ", size
		for (j = 0; j < size; j++) printf " i64"
		print ")"
		printf "(if (i64.ne (local.get %d) (i64.const 0)) (then unreachable))\n", size
		printf "(local.set %d (local.get 0)) (local.set %d (i64.const 5)) (local.set %d (i64.const 0x123456789a))\n", size, size - 1, size - 2
		printf "(i64.add (i64.add (local.get %d) (i64.mul (local.get %d) (local.get %d))) (call $deep (i32.wrap_i64 (local.get %d)))))\n", size, size - 1, size - 2, size
		sizes[i] = size
	}
	print ")"
	for (i = 1; i <= 3; i++) printf "(assert_return (invoke \"frame%d\" (i64.const 100)) (i64.const %.0f))\n", sizes[i], 100 + 5 * 78187493530 + 5051

	# offsets
	print "(module (memory 3)"
	no = split("0 1 2039 2040 2047 2048 4087 4088 4095 4096 32767 65535 65536 131071", os, " ")
	for (i = 1; i <= no; i++) printf "(func (export \"at%s\") (param i32 i64) (result i64) (i64.store offset=%s (local.get 0) (local.get 1)) (i64.load offset=%s (local.get 0)))\n", os[i], os[i], os[i]
	print "(func (export \"end\") (param i32) (result i32) (i32.load8_u offset=0xffffffff (local.get 0))))"
	for (i = 1; i <= no; i++) {
		printf "(assert_return (invoke \"at%s\" (i32.const 3) (i64.const 0x123456789abcdef0)) (i64.const 0x123456789abcdef0))\n", os[i]
		printf "(assert_return (invoke \"at%s\" (i32.const %d) (i64.const -2)) (i64.const -2))\n", os[i], 196600 - os[i]
		printf "(assert_trap (invoke \"at%s\" (i32.const %d) (i64.const -2)) \"out of bounds memory access\")\n", os[i], 196601 - os[i]
		printf "(assert_trap (invoke \"at%s\" (i32.const -1) (i64.const -2)) \"out of bounds memory access\")\n", os[i]
	}
	print "(assert_trap (invoke \"end\" (i32.const 1)) \"out of bounds memory access\")"
	print "(assert_trap (invoke \"end\" (i32.const -1)) \"out of bounds memory access\")"

	# copies & fills that overlap, checked byte by byte
	print "(module (memory 1) (func (export \"copy\") (param $to i32) (param $from i32) (param $n i32) (result i32) (local $i i32) (local $bad i32)"
	print "(loop $l (i32.store8 (local.get $i) (i32.mul (local.get $i) (i32.const 7))) (br_if $l (i32.lt_u (local.tee $i (i32.add (local.get $i) (i32.const 1))) (i32.const 256))))"
	print "(memory.copy (local.get $to) (local.get $from) (local.get $n)) (local.set $i (i32.const 0))"
	print "(loop $l (local.set $bad (i32.add (local.get $bad) (i32.ne (i32.load8_u (local.get $i)) (i32.and (i32.const 255) (i32.mul (i32.const 7) (select (i32.add (local.get $i) (i32.sub (local.get $from) (local.get $to))) (local.get $i) (i32.lt_u (i32.sub (local.get $i) (local.get $to)) (local.get $n)))))))) (br_if $l (i32.lt_u (local.tee $i (i32.add (local.get $i) (i32.const 1))) (i32.const 256)))) (local.get $bad))"
	print "(func (export \"fill\") (param $to i32) (param $v i32) (param $n i32) (result i32) (local $i i32) (local $bad i32)"
	print "(memory.fill (i32.const 0) (i32.const 1) (i32.const 256)) (memory.fill (local.get $to) (local.get $v) (local.get $n))"
	print "(loop $l (local.set $bad (i32.add (local.get $bad) (i32.ne (i32.load8_u (local.get $i)) (select (i32.and (local.get $v) (i32.const 255)) (i32.const 1) (i32.lt_u (i32.sub (local.get $i) (local.get $to)) (local.get $n)))))) (br_if $l (i32.lt_u (local.tee $i (i32.add (local.get $i) (i32.const 1))) (i32.const 256)))) (local.get $bad)))"
	nd = split("0 1 7 8 9 15 16 17 40", ds, " ")
	nl = split("0 1 7 8 9 15 16 17 31 32 33 100", ls, " ")
	for (i = 1; i <= nd; i++) for (j = 1; j <= nl; j++) {
		printf "(assert_return (invoke \"copy\" (i32.const 50) (i32.const %d) (i32.const %d)) (i32.const 0))\n", 50 + ds[i], ls[j]
		printf "(assert_return (invoke \"copy\" (i32.const %d) (i32.const 50) (i32.const %d)) (i32.const 0))\n", 50 + ds[i], ls[j]
		printf "(assert_return (invoke \"fill\" (i32.const %d) (i32.const 0x1fe) (i32.const %d)) (i32.const 0))\n", ds[i], ls[j]
	}

	# over 1 MiB of code between a jump & where it goes, forward & back, by a branch, a br_table, a call & a trap
	print "(module (memory 1) (func $near (param i32) (result i32) (i32.add (local.get 0) (i32.const 1)))"
	print "(func (export \"far\") (param $x i32) (result i32) (local $n i32) (local $y i32)"
	print "(block $end (block $out (loop $again (local.set $n (i32.add (local.get $n) (i32.const 1)))"
	print "(br_if $out (i32.eq (local.get $x) (i32.const 1))) (br_if $out (i32.eqz (local.get $x)))"
	print "(block $a (br_table $a $out $end (i32.sub (local.get $x) (i32.const 2))))"
	print "(if (i32.gt_s (local.get $x) (i32.const 0)) (then"
	for (i = 0; i < 50000; i++) print "(i32.store offset=70 (local.get $y) (i32.const 77))"
	print "))"
	print "(br_if $again (i32.lt_u (local.get $n) (i32.const 3)))))"
	print "(return (call $near (local.get $n)))) (i32.div_u (i32.const 1) (i32.const 0)))"
	print "(func (export \"after\") (param i32) (result i32) (call $near (local.get 0))))"
	print "(assert_return (invoke \"far\" (i32.const 0)) (i32.const 2))"
	print "(assert_return (invoke \"far\" (i32.const 1)) (i32.const 2))"
	print "(assert_return (invoke \"far\" (i32.const 2)) (i32.const 4))"
	print "(assert_return (invoke \"far\" (i32.const 3)) (i32.const 2))"
	print "(assert_trap (invoke \"far\" (i32.const 4)) \"integer divide by zero\")"
	print "(assert_return (invoke \"after\" (i32.const 8)) (i32.const 9))"
}
