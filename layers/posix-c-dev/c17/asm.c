// __asm__(type, "wasm text", args..) is an expression: the args go on the stack in order, the text runs, & what it leaves
// has that type. void leaves nothing.
//   __asm__(double, "f64.sqrt", x)      __asm__(int, "i32.load offset=4", p)      __asm__(void, "memory.copy", a, b, n)
// The text is instructions with spaces between, as many as wanted. What's on the stack is checked, & nothing is converted:
// a double wants a cast to be an f32. int, long & pointers are i32, long long is i64.
// Left out: blocks, branches, calls, locals, globals, SIMD & all atomics but notify & the fence, as _Atomic has those
#include "c17.h"

// Each row is instructions with codes that follow on from each other, & what they take & leave, of i l f d
static const struct { int op; const char *sig, *names; } ops[] = {
	{ 0x00, ">", "unreachable nop" },
	{ 0x08, "i>", "throw" },
	{ 0x1a, "?>", "drop select" },
	{ 0x28, "i>i", "i32.load" }, { 0x29, "i>l", "i64.load" }, { 0x2a, "i>f", "f32.load" }, { 0x2b, "i>d", "f64.load" },
	{ 0x2c, "i>i", "i32.load8_s i32.load8_u i32.load16_s i32.load16_u" },
	{ 0x30, "i>l", "i64.load8_s i64.load8_u i64.load16_s i64.load16_u i64.load32_s i64.load32_u" },
	{ 0x36, "ii>", "i32.store" }, { 0x37, "il>", "i64.store" }, { 0x38, "if>", "f32.store" }, { 0x39, "id>", "f64.store" },
	{ 0x3a, "ii>", "i32.store8 i32.store16" }, { 0x3c, "il>", "i64.store8 i64.store16 i64.store32" },
	{ 0x3f, ">i", "memory.size" }, { 0x40, "i>i", "memory.grow" },
	{ 0x41, ">i", "i32.const" }, { 0x42, ">l", "i64.const" }, { 0x43, ">f", "f32.const" }, { 0x44, ">d", "f64.const" },
	{ 0x45, "i>i", "i32.eqz" },
	{ 0x46, "ii>i", "i32.eq i32.ne i32.lt_s i32.lt_u i32.gt_s i32.gt_u i32.le_s i32.le_u i32.ge_s i32.ge_u" },
	{ 0x50, "l>i", "i64.eqz" },
	{ 0x51, "ll>i", "i64.eq i64.ne i64.lt_s i64.lt_u i64.gt_s i64.gt_u i64.le_s i64.le_u i64.ge_s i64.ge_u" },
	{ 0x5b, "ff>i", "f32.eq f32.ne f32.lt f32.gt f32.le f32.ge" },
	{ 0x61, "dd>i", "f64.eq f64.ne f64.lt f64.gt f64.le f64.ge" },
	{ 0x67, "i>i", "i32.clz i32.ctz i32.popcnt" },
	{ 0x6a, "ii>i", "i32.add i32.sub i32.mul i32.div_s i32.div_u i32.rem_s i32.rem_u i32.and i32.or i32.xor i32.shl i32.shr_s i32.shr_u i32.rotl i32.rotr" },
	{ 0x79, "l>l", "i64.clz i64.ctz i64.popcnt" },
	{ 0x7c, "ll>l", "i64.add i64.sub i64.mul i64.div_s i64.div_u i64.rem_s i64.rem_u i64.and i64.or i64.xor i64.shl i64.shr_s i64.shr_u i64.rotl i64.rotr" },
	{ 0x8b, "f>f", "f32.abs f32.neg f32.ceil f32.floor f32.trunc f32.nearest f32.sqrt" },
	{ 0x92, "ff>f", "f32.add f32.sub f32.mul f32.div f32.min f32.max f32.copysign" },
	{ 0x99, "d>d", "f64.abs f64.neg f64.ceil f64.floor f64.trunc f64.nearest f64.sqrt" },
	{ 0xa0, "dd>d", "f64.add f64.sub f64.mul f64.div f64.min f64.max f64.copysign" },
	{ 0xa7, "l>i", "i32.wrap_i64" },
	{ 0xa8, "f>i", "i32.trunc_f32_s i32.trunc_f32_u" }, { 0xaa, "d>i", "i32.trunc_f64_s i32.trunc_f64_u" },
	{ 0xac, "i>l", "i64.extend_i32_s i64.extend_i32_u" },
	{ 0xae, "f>l", "i64.trunc_f32_s i64.trunc_f32_u" }, { 0xb0, "d>l", "i64.trunc_f64_s i64.trunc_f64_u" },
	{ 0xb2, "i>f", "f32.convert_i32_s f32.convert_i32_u" }, { 0xb4, "l>f", "f32.convert_i64_s f32.convert_i64_u" },
	{ 0xb6, "d>f", "f32.demote_f64" },
	{ 0xb7, "i>d", "f64.convert_i32_s f64.convert_i32_u" }, { 0xb9, "l>d", "f64.convert_i64_s f64.convert_i64_u" },
	{ 0xbb, "f>d", "f64.promote_f32" },
	{ 0xbc, "f>i", "i32.reinterpret_f32" }, { 0xbd, "d>l", "i64.reinterpret_f64" },
	{ 0xbe, "i>f", "f32.reinterpret_i32" }, { 0xbf, "l>d", "f64.reinterpret_i64" },
	{ 0xc0, "i>i", "i32.extend8_s i32.extend16_s" }, { 0xc2, "l>l", "i64.extend8_s i64.extend16_s i64.extend32_s" },
	{ 0xfc00, "f>i", "i32.trunc_sat_f32_s i32.trunc_sat_f32_u" }, { 0xfc02, "d>i", "i32.trunc_sat_f64_s i32.trunc_sat_f64_u" },
	{ 0xfc04, "f>l", "i64.trunc_sat_f32_s i64.trunc_sat_f32_u" }, { 0xfc06, "d>l", "i64.trunc_sat_f64_s i64.trunc_sat_f64_u" },
	{ 0xfc0a, "iii>", "memory.copy memory.fill" },
	{ 0xfe00, "ii>i", "memory.atomic.notify" }, { 0xfe03, ">", "atomic.fence" },
	{ 0 }
};

static Tok *at;        // for errors
static Buf stack;      // the type of each value on it
static bool dead;      // after unreachable or throw, where the stack has whatever is wanted

static const char *tname(int c) { return c == 'i' ? "i32" : c == 'l' ? "i64" : c == 'f' ? "f32" : "f64"; }

// Takes a value of type c, or of any type with ?, & gives its type
static int pop(int c, const char *w) {
	if (!stack.n) {
		if (dead) return c;
		die(at, "%s needs more on the stack", w);
	}
	int h = stack.p[--stack.n];
	if (c == '?' || h == '?') return h;
	if (h != c) die(at, "%s needs an %s, not an %s", w, tname(c), tname(h));
	return h;
}

// The next word of *s, NULL at its end
static char *word(const char **s) {
	*s += strspn(*s, " \t\n");
	int n = strcspn(*s, " \t\n");
	if (!n) return NULL;
	char *w = mk(n + 1);
	memcpy(w, *s, n);
	*s += n;
	return w;
}

static u64 number(const char *w, const char *s) {
	char *e;
	u64 v = *s == '-' ? (u64)strtoll(s, &e, 0) : strtoull(s, &e, 0);
	if (e == s || *e) die(at, "%s needs a number, not %s", w, s);
	return v;
}

// offset= & align= of a load or store
static void memarg(const char *w, const char **s, Buf *b) {
	const char *p = strpbrk(w + 4, "123468");
	// its size is at the end of its name, or else that of its type. notify has neither
	bool notify = *w == 'm';
	int n = notify ? 32 : p ? atoi(p) : atoi(w + 1);
	int most = n == 64 ? 3 : n == 32 ? 2 : n == 16 ? 1 : 0, align = most;
	u64 off = 0;
	for (;;) {
		const char *was = *s;
		char *a = word(s);
		if (a && !strncmp(a, "offset=", 7)) {
			off = number(w, a + 7);
			if (off >> 32) die(at, "%s: the offset is too large", w);
		} else if (a && !strncmp(a, "align=", 6)) {
			u64 v = number(w, a + 6);
			for (align = 0; align < most && 1 << align < v; align++);
			if (1 << align != v || notify && align != most) die(at, "%s can't have %s", w, a);
		} else { *s = was; break; }
	}
	uleb(b, align);
	uleb(b, off);
}

// Puts the code of the text s in b. args has the types of its args, want that of its value
void assemble(Tok *t, const char *s, const char *args, int want, Buf *b) {
	at = t;
	dead = false;
	stack.n = 0;
	putn(&stack, args, strlen(args));
	char *w;
	while ((w = word(&s))) {
		int i, c = 0, n = strlen(w);
		for (i = 0; ops[i].names; i++) {
			c = ops[i].op;
			const char *p = ops[i].names;
			while (strncmp(p, w, n) || (p[n] && p[n] != ' ')) {
				p = strchr(p, ' ');
				if (!p) break;
				p++;
				c++;
			}
			if (p) break;
		}
		if (!ops[i].names) die(t, "%s isn't an instruction __asm__ has", w);

		if (c == 0x1b) {
			pop('i', w);
			int y = pop('?', w), x = pop(y, w);
			put1(&stack, x == '?' ? y : x);
		} else {
			const char *sig = ops[i].sig, *to = strchr(sig, '>');
			for (const char *p = to; p-- > sig;) pop(*p, w);
			if (to[1]) put1(&stack, to[1]);
		}

		if (c > 255) put1(b, c >> 8);
		put1(b, c & 255);
		if (c >= 0x28 && c <= 0x3e || c == 0xfe00) memarg(w, &s, b);
		else if (c >= 0x41 && c <= 0x44 || c == 8) {
			char *a = word(&s);
			if (!a) die(t, "%s needs a number", w);
			if (c >= 0x43) {
				char *e;
				double d = strtod(a, &e);
				float f = d;
				if (e == a || *e) die(t, "%s needs a number, not %s", w, a);
				if (c == 0x43) putn(b, &f, 4);
				else putn(b, &d, 8);
			} else {
				u64 v = number(w, a);
				if (c == 8) {
					if (v) die(t, "the only tag is 0");
					put1(b, 0);
				} else if (c == 0x41) {
					if ((i64)v < -2147483648ll || (i64)v > 4294967295ll) die(t, "%s doesn't fit in an i32", a);
					sleb(b, (int)v);
				} else sleb(b, v);
			}
		} else if (c == 0x3f || c == 0x40 || c == 0xfc0b || c == 0xfe03) put1(b, 0);
		else if (c == 0xfc0a) { put1(b, 0); put1(b, 0); }
		if (c == 0 || c == 8) {
			dead = true;
			stack.n = 0;
		}
	}
	if (want != 'v') pop(want, "__asm__");
	if (stack.n) die(t, "__asm__ leaves too much on the stack");
}
