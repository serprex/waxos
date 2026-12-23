// Vector ops, by wasm's opcode after 0xfd. Lanes are worked on as arrays, which rustc makes vector code of where it can
use crate::num;
use core::array::from_fn;
use core::mem::transmute_copy;

type I8 = [i8; 16];
type U8 = [u8; 16];
type I16 = [i16; 8];
type U16 = [u16; 8];
type I32 = [i32; 4];
type U32 = [u32; 4];
type I64 = [i64; 2];
type U64 = [u64; 2];
type F32 = [f32; 4];
type F64 = [f64; 2];

// The same 16 bytes as another type. All those above are fine with any bits
fn cast<A: Copy, B: Copy>(a: A) -> B {
	const { assert!(size_of::<A>() == 16 && size_of::<B>() == 16) };
	// SAFETY: they're of one size, & only used with those types
	unsafe { transmute_copy(&a) }
}
macro_rules! v {
	($t:ty, $x:expr) => {
		cast::<u128, $t>($x)
	};
}
macro_rules! out {
	($t:ty, $x:expr) => {
		cast::<$t, u128>($x)
	};
}
// each lane of x with f
macro_rules! un {
	($t:ty, $x:expr, $f:expr) => {{
		let a = v!($t, $x);
		out!($t, a.map($f))
	}};
}
macro_rules! bin {
	($t:ty, $x:expr, $y:expr, $f:expr) => {{
		let (a, b) = (v!($t, $x), v!($t, $y));
		out!($t, from_fn(|i| $f(a[i], b[i])))
	}};
}
// a compare: all ones when so
macro_rules! cmp {
	($t:ty, $m:ty, $x:expr, $y:expr, $op:tt) => {{
		let (a, b) = (v!($t, $x), v!($t, $y));
		out!($m, from_fn(|i| if a[i] $op b[i] { !0 } else { 0 }))
	}};
}
macro_rules! six {
	($s:ty, $u:ty, $c:expr, $x:expr, $y:expr) => {
		match $c {
			0 => cmp!($u, $u, $x, $y, ==),
			1 => cmp!($u, $u, $x, $y, !=),
			2 => cmp!($s, $u, $x, $y, <),
			3 => cmp!($u, $u, $x, $y, <),
			4 => cmp!($s, $u, $x, $y, >),
			5 => cmp!($u, $u, $x, $y, >),
			6 => cmp!($s, $u, $x, $y, <=),
			7 => cmp!($u, $u, $x, $y, <=),
			8 => cmp!($s, $u, $x, $y, >=),
			_ => cmp!($u, $u, $x, $y, >=),
		}
	};
}
macro_rules! fcmp {
	($f:ty, $u:ty, $c:expr, $x:expr, $y:expr) => {
		match $c {
			0 => cmp!($f, $u, $x, $y, ==),
			1 => cmp!($f, $u, $x, $y, !=),
			2 => cmp!($f, $u, $x, $y, <),
			3 => cmp!($f, $u, $x, $y, >),
			4 => cmp!($f, $u, $x, $y, <=),
			_ => cmp!($f, $u, $x, $y, >=),
		}
	};
}
// shl, shr_s & shr_u by n
macro_rules! shift {
	($s:ty, $u:ty, $c:expr, $x:expr, $n:expr) => {
		match $c {
			0 => un!($u, $x, |a| a.wrapping_shl($n)),
			1 => un!($s, $x, |a| a.wrapping_shr($n)),
			_ => un!($u, $x, |a| a.wrapping_shr($n)),
		}
	};
}
// both vectors' lanes, half as wide & kept in range
macro_rules! narrow {
	($t:ty, $o:ty, $e:ty, $x:expr, $y:expr) => {{
		let (a, b) = (v!($t, $x), v!($t, $y));
		let n = a.len();
		out!($o, from_fn(|i| (if i < n { a[i] } else { b[i - n] }).clamp(<$e>::MIN as _, <$e>::MAX as _) as $e))
	}};
}
// the low lanes, or the high ones, twice as wide
macro_rules! extend {
	($t:ty, $o:ty, $x:expr, $high:expr) => {{
		let a = v!($t, $x);
		let n = if $high { a.len() / 2 } else { 0 };
		out!($o, from_fn(|i| a[n + i] as _))
	}};
}
macro_rules! extmul {
	($t:ty, $o:ty, $x:expr, $y:expr, $high:expr) => {
		bin!($o, extend!($t, $o, $x, $high), extend!($t, $o, $y, $high), |a, b| a * b)
	};
}
macro_rules! pairs {
	($t:ty, $o:ty, $e:ty, $x:expr) => {{
		let a = v!($t, $x);
		out!($o, from_fn(|i| a[2 * i] as $e + a[2 * i + 1] as $e))
	}};
}
// ops an integer type of any width has, from those of i16 on: i8's & the rest are close enough to share
macro_rules! bits {
	($t:ty, $x:expr) => {{
		let a = v!($t, $x);
		let mut r = 0;
		for (i, a) in a.iter().enumerate() {
			r |= ((*a < 0) as u128) << i;
		}
		r
	}};
}

fn dot(x: u128, y: u128) -> I16 {
	let (a, b) = (v!(I8, x), v!(I8, y));
	from_fn(|i| (a[2 * i] as i16 * b[2 * i] as i16).wrapping_add(a[2 * i + 1] as i16 * b[2 * i + 1] as i16))
}

fn select(x: u128, y: u128, m: u128) -> u128 {
	x & m | y & !m
}

fn f32s(x: u128, f: impl Fn(f64) -> f64) -> u128 {
	un!(F32, x, |a| f(a as f64) as f32)
}

pub fn shuffle(x: u128, y: u128, lanes: [u8; 16]) -> u128 {
	let (a, b) = (v!(U8, x), v!(U8, y));
	out!(U8, lanes.map(|l| if l < 16 { a[l as usize & 15] } else { b[l as usize & 15] }))
}

// Ops from memory that widen or repeat what's loaded: v has its bytes
pub fn loaded(c: u16, v: u64) -> u128 {
	let x = v as u128;
	match c {
		1 => extend!(I8, I16, x, false),
		2 => extend!(U8, U16, x, false),
		3 => extend!(I16, I32, x, false),
		4 => extend!(U16, U32, x, false),
		5 => extend!(I32, I64, x, false),
		6 => extend!(U32, U64, x, false),
		7 => out!(U8, [v as u8; 16]),
		8 => out!(U16, [v as u16; 8]),
		9 => out!(U32, [v as u32; 4]),
		10 => out!(U64, [v; 2]),
		_ => x,
	}
}

// Puts the 1 << log bytes of v in lane n of x
pub fn set_lane(x: u128, log: u32, n: u32, v: u64) -> u128 {
	let w = 8u32 << log;
	let m = (!0u128 >> (128 - w)) << (n * w);
	x & !m | (v as u128) << (n * w) & m
}
pub fn lane(x: u128, log: u32, n: u32) -> u64 {
	let w = 8u32 << log;
	(x >> (n * w)) as u64 & (!0 >> (64 - w))
}

// One that gives an i32 has it in the low bits, as has a lane taken out. What's shifted by or put in is in y the same way
pub fn op(c: u16, x: u128, y: u128, z: u128, n: u32) -> u128 {
	let s = y as u32;
	match c {
		14 | 0x100 => {
			let (a, b) = (v!(U8, x), v!(U8, y));
			out!(U8, b.map(|i| if i < 16 { a[i as usize] } else { 0 }))
		}
		15 => loaded(7, x as u64),
		16 => loaded(8, x as u64),
		17 | 19 => loaded(9, x as u64),
		18 | 20 => loaded(10, x as u64),
		21 => lane(x, 0, n) as i8 as i32 as u32 as u128,
		22 => lane(x, 0, n) as u128,
		23 => set_lane(x, 0, n, y as u64),
		24 => lane(x, 1, n) as i16 as i32 as u32 as u128,
		25 => lane(x, 1, n) as u128,
		26 => set_lane(x, 1, n, y as u64),
		27 | 31 => lane(x, 2, n) as u128,
		28 | 32 => set_lane(x, 2, n, y as u64),
		29 | 33 => lane(x, 3, n) as u128,
		30 | 34 => set_lane(x, 3, n, y as u64),
		35..=44 => six!(I8, U8, c - 35, x, y),
		45..=54 => six!(I16, U16, c - 45, x, y),
		55..=64 => six!(I32, U32, c - 55, x, y),
		65..=70 => fcmp!(F32, U32, c - 65, x, y),
		71..=76 => fcmp!(F64, U64, c - 71, x, y),
		77 => !x,
		78 => x & y,
		79 => x & !y,
		80 => x | y,
		81 => x ^ y,
		82 | 0x109..=0x10c => select(x, y, z),
		83 => (x != 0) as u128,
		94 => {
			let a = v!(F64, x);
			out!(F32, [a[0] as f32, a[1] as f32, 0.0, 0.0])
		}
		95 => {
			let a = v!(F32, x);
			out!(F64, [a[0] as f64, a[1] as f64])
		}
		96 => un!(I8, x, i8::wrapping_abs),
		97 => un!(I8, x, i8::wrapping_neg),
		98 => un!(U8, x, |a| a.count_ones() as u8),
		99 => v!(U8, x).iter().all(|a| *a != 0) as u128,
		#[cfg(target_arch = "x86_64")]
		100 => unsafe { core::arch::x86_64::_mm_movemask_epi8(cast::<u128, core::arch::x86_64::__m128i>(x)) as u128 },
		#[cfg(not(target_arch = "x86_64"))]
		100 => bits!(I8, x),
		101 => narrow!(I16, I8, i8, x, y),
		102 => narrow!(I16, U8, u8, x, y),
		103 => f32s(x, num::ceil),
		104 => f32s(x, num::floor),
		105 => f32s(x, num::trunc),
		106 => f32s(x, num::nearest),
		107..=109 => shift!(I8, U8, c - 107, x, s),
		110 => bin!(U8, x, y, u8::wrapping_add),
		111 => bin!(I8, x, y, i8::saturating_add),
		112 => bin!(U8, x, y, u8::saturating_add),
		113 => bin!(U8, x, y, u8::wrapping_sub),
		114 => bin!(I8, x, y, i8::saturating_sub),
		115 => bin!(U8, x, y, u8::saturating_sub),
		116 => un!(F64, x, num::ceil),
		117 => un!(F64, x, num::floor),
		118 => bin!(I8, x, y, Ord::min),
		119 => bin!(U8, x, y, Ord::min),
		120 => bin!(I8, x, y, Ord::max),
		121 => bin!(U8, x, y, Ord::max),
		122 => un!(F64, x, num::trunc),
		123 => bin!(U8, x, y, |a, b| ((a as u16 + b as u16 + 1) >> 1) as u8),
		124 => pairs!(I8, I16, i16, x),
		125 => pairs!(U8, U16, u16, x),
		126 => pairs!(I16, I32, i32, x),
		127 => pairs!(U16, U32, u32, x),
		128 => un!(I16, x, i16::wrapping_abs),
		129 => un!(I16, x, i16::wrapping_neg),
		130 | 0x111 => bin!(I16, x, y, |a, b| ((a as i32 * b as i32 + 0x4000) >> 15).min(32767) as i16),
		131 => v!(U16, x).iter().all(|a| *a != 0) as u128,
		132 => bits!(I16, x),
		133 => narrow!(I32, I16, i16, x, y),
		134 => narrow!(I32, U16, u16, x, y),
		135 | 136 => extend!(I8, I16, x, c == 136),
		137 | 138 => extend!(U8, U16, x, c == 138),
		139..=141 => shift!(I16, U16, c - 139, x, s),
		142 => bin!(U16, x, y, u16::wrapping_add),
		143 => bin!(I16, x, y, i16::saturating_add),
		144 => bin!(U16, x, y, u16::saturating_add),
		145 => bin!(U16, x, y, u16::wrapping_sub),
		146 => bin!(I16, x, y, i16::saturating_sub),
		147 => bin!(U16, x, y, u16::saturating_sub),
		148 => un!(F64, x, num::nearest),
		149 => bin!(U16, x, y, u16::wrapping_mul),
		150 => bin!(I16, x, y, Ord::min),
		151 => bin!(U16, x, y, Ord::min),
		152 => bin!(I16, x, y, Ord::max),
		153 => bin!(U16, x, y, Ord::max),
		155 => bin!(U16, x, y, |a, b| ((a as u32 + b as u32 + 1) >> 1) as u16),
		156 | 157 => extmul!(I8, I16, x, y, c == 157),
		158 | 159 => extmul!(U8, U16, x, y, c == 159),
		160 => un!(I32, x, i32::wrapping_abs),
		161 => un!(I32, x, i32::wrapping_neg),
		163 => v!(U32, x).iter().all(|a| *a != 0) as u128,
		164 => bits!(I32, x),
		167 | 168 => extend!(I16, I32, x, c == 168),
		169 | 170 => extend!(U16, U32, x, c == 170),
		171..=173 => shift!(I32, U32, c - 171, x, s),
		174 => bin!(U32, x, y, u32::wrapping_add),
		177 => bin!(U32, x, y, u32::wrapping_sub),
		181 => bin!(U32, x, y, u32::wrapping_mul),
		182 => bin!(I32, x, y, Ord::min),
		183 => bin!(U32, x, y, Ord::min),
		184 => bin!(I32, x, y, Ord::max),
		185 => bin!(U32, x, y, Ord::max),
		186 => {
			let (a, b) = (v!(I16, x), v!(I16, y));
			out!(I32, from_fn(|i| (a[2 * i] as i32 * b[2 * i] as i32).wrapping_add(a[2 * i + 1] as i32 * b[2 * i + 1] as i32)))
		}
		188 | 189 => extmul!(I16, I32, x, y, c == 189),
		190 | 191 => extmul!(U16, U32, x, y, c == 191),
		192 => un!(I64, x, i64::wrapping_abs),
		193 => un!(I64, x, i64::wrapping_neg),
		195 => v!(U64, x).iter().all(|a| *a != 0) as u128,
		196 => bits!(I64, x),
		199 | 200 => extend!(I32, I64, x, c == 200),
		201 | 202 => extend!(U32, U64, x, c == 202),
		203..=205 => shift!(I64, U64, c - 203, x, s),
		206 => bin!(U64, x, y, u64::wrapping_add),
		209 => bin!(U64, x, y, u64::wrapping_sub),
		213 => bin!(U64, x, y, u64::wrapping_mul),
		214 => cmp!(I64, U64, x, y, ==),
		215 => cmp!(I64, U64, x, y, !=),
		216 => cmp!(I64, U64, x, y, <),
		217 => cmp!(I64, U64, x, y, >),
		218 => cmp!(I64, U64, x, y, <=),
		219 => cmp!(I64, U64, x, y, >=),
		220 | 221 => extmul!(I32, I64, x, y, c == 221),
		222 | 223 => extmul!(U32, U64, x, y, c == 223),
		224 => un!(U32, x, |a| a & !(1 << 31)),
		225 => un!(U32, x, |a| a ^ 1 << 31),
		227 => f32s(x, num::sqrt),
		228 => bin!(F32, x, y, |a: f32, b| a + b),
		229 => bin!(F32, x, y, |a: f32, b| a - b),
		230 => bin!(F32, x, y, |a: f32, b| a * b),
		231 => bin!(F32, x, y, |a: f32, b| a / b),
		232 | 0x10d => bin!(F32, x, y, num::min32),
		233 | 0x10e => bin!(F32, x, y, num::max32),
		234 => bin!(F32, x, y, |a, b| if b < a { b } else { a }),
		235 => bin!(F32, x, y, |a, b| if a < b { b } else { a }),
		236 => un!(U64, x, |a| a & !(1 << 63)),
		237 => un!(U64, x, |a| a ^ 1 << 63),
		239 => un!(F64, x, num::sqrt),
		240 => bin!(F64, x, y, |a: f64, b| a + b),
		241 => bin!(F64, x, y, |a: f64, b| a - b),
		242 => bin!(F64, x, y, |a: f64, b| a * b),
		243 => bin!(F64, x, y, |a: f64, b| a / b),
		244 | 0x10f => bin!(F64, x, y, num::min64),
		245 | 0x110 => bin!(F64, x, y, num::max64),
		246 => bin!(F64, x, y, |a, b| if b < a { b } else { a }),
		247 => bin!(F64, x, y, |a, b| if a < b { b } else { a }),
		248 | 0x101 => out!(I32, v!(F32, x).map(|a| a as i32)),
		249 | 0x102 => out!(U32, v!(F32, x).map(|a| a as u32)),
		250 => out!(F32, v!(I32, x).map(|a| a as f32)),
		251 => out!(F32, v!(U32, x).map(|a| a as f32)),
		252 | 0x103 => {
			let a = v!(F64, x);
			out!(I32, [a[0] as i32, a[1] as i32, 0, 0])
		}
		253 | 0x104 => {
			let a = v!(F64, x);
			out!(U32, [a[0] as u32, a[1] as u32, 0, 0])
		}
		254 => {
			let a = v!(I32, x);
			out!(F64, [a[0] as f64, a[1] as f64])
		}
		255 => {
			let a = v!(U32, x);
			out!(F64, [a[0] as f64, a[1] as f64])
		}
		// relaxed madd & nmadd round twice, which they may
		0x105 | 0x106 => {
			let (a, b, d) = (v!(F32, x), v!(F32, y), v!(F32, z));
			let g = if c == 0x106 { -1.0 } else { 1.0 };
			out!(F32, from_fn(|i| g * a[i] * b[i] + d[i]))
		}
		0x107 | 0x108 => {
			let (a, b, d) = (v!(F64, x), v!(F64, y), v!(F64, z));
			let g = if c == 0x108 { -1.0 } else { 1.0 };
			out!(F64, from_fn(|i| g * a[i] * b[i] + d[i]))
		}
		0x112 => out!(I16, dot(x, y)),
		0x113 => {
			let (a, d) = (dot(x, y), v!(I32, z));
			out!(I32, from_fn(|i| (a[2 * i] as i32 + a[2 * i + 1] as i32).wrapping_add(d[i])))
		}
		_ => unreachable!(),
	}
}
