// The number ops that run.rs has no code of its own for, by wasm's opcode. Slots hold the bits, an i32 or f32 in the low half
use crate::Trap;

pub fn sqrt(x: f64) -> f64 {
	#[cfg(target_arch = "x86_64")]
	unsafe {
		use core::arch::x86_64::*;
		_mm_cvtsd_f64(_mm_sqrt_pd(_mm_set1_pd(x)))
	}
	#[cfg(not(target_arch = "x86_64"))]
	compile_error!("sqrt needs an instruction of this machine")
}

// x, with a NaN made a quiet one
fn quiet(x: f64) -> f64 {
	if x != x { f64::from_bits(x.to_bits() | 1 << 51) } else { x }
}

// from here on a double has no fraction
const WHOLE: f64 = (1u64 << 52) as f64;

pub fn trunc(x: f64) -> f64 {
	if x.abs() < WHOLE { (x as i64 as f64).copysign(x) } else { quiet(x) }
}
pub fn floor(x: f64) -> f64 {
	let t = trunc(x);
	if t > x { t - 1.0 } else { t }
}
pub fn ceil(x: f64) -> f64 {
	let t = trunc(x);
	if t < x { t + 1.0 } else { t }
}
pub fn nearest(x: f64) -> f64 {
	let w = WHOLE.copysign(x);
	if x.abs() < WHOLE { (x + w - w).copysign(x) } else { quiet(x) }
}

macro_rules! minmax {
	($min:ident $max:ident $t:ty) => {
		pub fn $min(a: $t, b: $t) -> $t {
			if a != a || b != b {
				a + b
			} else if a == b {
				if a.is_sign_negative() { a } else { b }
			} else if a < b {
				a
			} else {
				b
			}
		}
		pub fn $max(a: $t, b: $t) -> $t {
			if a != a || b != b {
				a + b
			} else if a == b {
				if a.is_sign_negative() { b } else { a }
			} else if a > b {
				a
			} else {
				b
			}
		}
	};
}
minmax!(min32 max32 f32);
minmax!(min64 max64 f64);

// x as an integer, when it's between lo & hi, which don't count
fn whole(x: f64, lo: f64, hi: f64) -> Result<f64, Trap> {
	if x != x {
		Err(Trap::BadConversion)
	} else if x > lo && x < hi {
		Ok(x)
	} else {
		Err(Trap::Overflow)
	}
}

pub fn un(c: u8, v: u64) -> Result<u64, Trap> {
	let i = v as u32;
	let f = f32::from_bits(i);
	let d = f64::from_bits(v);
	let r32 = |x: f64| (x as f32).to_bits() as u64;
	const P31: f64 = 2147483648.0;
	const P63: f64 = 9223372036854775808.0;
	Ok(match c {
		0x67 => i.leading_zeros() as u64,
		0x68 => i.trailing_zeros() as u64,
		0x69 => i.count_ones() as u64,
		0x79 => v.leading_zeros() as u64,
		0x7a => v.trailing_zeros() as u64,
		0x7b => v.count_ones() as u64,
		0x8b => (i & !(1 << 31)) as u64,
		0x8c => (i ^ 1 << 31) as u64,
		0x8d => r32(ceil(f as f64)),
		0x8e => r32(floor(f as f64)),
		0x8f => r32(trunc(f as f64)),
		0x90 => r32(nearest(f as f64)),
		// right for all, as a double has more than twice the bits
		0x91 => r32(sqrt(f as f64)),
		0x99 => v & !(1 << 63),
		0x9a => v ^ 1 << 63,
		0x9b => ceil(d).to_bits(),
		0x9c => floor(d).to_bits(),
		0x9d => trunc(d).to_bits(),
		0x9e => nearest(d).to_bits(),
		0x9f => sqrt(d).to_bits(),
		0xa8 => whole(f as f64, -P31 - 1.0, P31)? as i32 as u32 as u64,
		0xa9 => whole(f as f64, -1.0, P31 * 2.0)? as u32 as u64,
		0xaa => whole(d, -P31 - 1.0, P31)? as i32 as u32 as u64,
		0xab => whole(d, -1.0, P31 * 2.0)? as u32 as u64,
		// the double just under -2^63 is 2048 less
		0xae => whole(f as f64, -P63 - 2048.0, P63)? as i64 as u64,
		0xaf => whole(f as f64, -1.0, P63 * 2.0)? as u64,
		0xb0 => whole(d, -P63 - 2048.0, P63)? as i64 as u64,
		0xb1 => whole(d, -1.0, P63 * 2.0)? as u64,
		0xb2 => (i as i32 as f32).to_bits() as u64,
		0xb3 => (i as f32).to_bits() as u64,
		0xb4 => (v as i64 as f32).to_bits() as u64,
		0xb5 => (v as f32).to_bits() as u64,
		0xb6 => r32(d),
		0xb7 => (i as i32 as f64).to_bits(),
		0xb8 => (i as f64).to_bits(),
		0xb9 => (v as i64 as f64).to_bits(),
		0xba => (v as f64).to_bits(),
		0xbb => (f as f64).to_bits(),
		0xc0 => i as i8 as i32 as u32 as u64,
		0xc1 => i as i16 as i32 as u32 as u64,
		0xc2 => v as i8 as i64 as u64,
		0xc3 => v as i16 as i64 as u64,
		0xc4 => v as i32 as i64 as u64,
		0xc5 => f as i32 as u32 as u64,
		0xc6 => f as u32 as u64,
		0xc7 => d as i32 as u32 as u64,
		0xc8 => d as u32 as u64,
		0xc9 => f as i64 as u64,
		0xca => f as u64,
		0xcb => d as i64 as u64,
		0xcc => d as u64,
		_ => unreachable!(),
	})
}

pub fn bin(c: u8, x: u64, y: u64) -> u64 {
	let (i, j) = (x as u32, y as u32);
	let (f, g) = (f32::from_bits(i), f32::from_bits(j));
	let (d, e) = (f64::from_bits(x), f64::from_bits(y));
	let r = |x: f32| x.to_bits() as u64;
	match c {
		0x5b => (f == g) as u64,
		0x5c => (f != g) as u64,
		0x5d => (f < g) as u64,
		0x5e => (f > g) as u64,
		0x5f => (f <= g) as u64,
		0x60 => (f >= g) as u64,
		0x77 => i.rotate_left(j & 31) as u64,
		0x78 => i.rotate_right(j & 31) as u64,
		0x89 => x.rotate_left(j & 63),
		0x8a => x.rotate_right(j & 63),
		0x92 => r(f + g),
		0x93 => r(f - g),
		0x94 => r(f * g),
		0x95 => r(f / g),
		0x96 => r(min32(f, g)),
		0x97 => r(max32(f, g)),
		0x98 => (i & !(1 << 31) | j & 1 << 31) as u64,
		0xa4 => min64(d, e).to_bits(),
		0xa5 => max64(d, e).to_bits(),
		0xa6 => x & !(1 << 63) | y & 1 << 63,
		_ => unreachable!(),
	}
}
