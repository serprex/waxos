// Runs code. A wasm call pushes a frame & goes on in the same loop, also to another instance. For what needs the host, run
// returns with its state saved in Core, & is called again after, so there's no Rust code on the stack under a program that waits
use crate::Trap;
use crate::bulk::{self, Stop};
use crate::code::Op;
use crate::core::{Core, Frame, HOST_INST, TOP, get, put};
use crate::{num, simd};
use core::mem::transmute;
use core::sync::atomic::Ordering;

pub enum Ev {
	// the func that was called first returned. Its results are where its frame was
	Done,
	// call this func of the host's, with its args at that slot
	Host(u32, u32),
	Tick,
	// find room for this many bytes in the heap, then do the op again
	Heap(usize),
	// grow this memory by that many pages, & put what it was in the slot
	Memory(u32, u64, u32),
	// grow this table by the i64 in the slot after the one here, which has what to fill it with
	Table(u32, u32),
	Trap(Trap),
	// nothing catches this
	Thrown,
	// go on at the place in Core, which isn't for the one that ran
	Go,
}

// The bytes at an address with an offset, if there are n
#[inline(always)]
fn far(c: &Core, inst: *const crate::core::Inst, addr: u64, off: u64, w: u64, n: u64) -> Option<*mut u8> {
	// SAFETY: inst is the one running
	let m = &c.mems[unsafe { ((&*inst).mems)[w as u32 as usize] } as usize];
	let addr = if w >> 32 & 1 != 0 { addr } else { addr as u32 as u64 };
	let at = addr.checked_add(off)?;
	if at.checked_add(n)? > m.len as u64 {
		return None;
	}
	// SAFETY: it's in bounds
	Some(unsafe { m.ptr.add(at as usize) })
}

// SAFETY: c has a frame of checked code to run. All that's read through pointers here is in bounds as compile.rs checked the
// code & made each frame large enough, or as it's checked here
// MINE is the top bit of the places this is to run. It's 0, or TOP in tests, where a second one of these stands in for compiled code
pub unsafe fn run<const MINE: u32>(c: &mut Core) -> Ev {
	unsafe {
		let mut stack;
		let mut fp: *mut u64;
		let mut inst: *const crate::core::Inst;
		let mut code: *const u64;
		let mut globals: *mut u64;
		let mut mem: *mut u8;
		let mut mlen: usize;
		// after a change of instance
		macro_rules! enter_inst {
			() => {
				inst = c.insts.as_ptr().add(c.inst as usize);
				code = (&*inst).m.code.as_ptr();
				globals = c.gslots.as_mut_ptr().add((&*inst).gbase as usize);
				(mem, mlen) = match (&*inst).mems.first() {
					Some(&m) => (c.mems[m as usize].ptr, c.mems[m as usize].len),
					None => (core::ptr::null_mut(), 0),
				};
			};
		}
		enter_inst!();
		stack = c.stack.as_mut_ptr();
		let mut end = stack.add(c.stack.len());
		fp = stack.add(c.fp as usize);
		let mut pc = code.add((c.pc & !TOP) as usize);
		let mut w;

		macro_rules! stop {
			($e:expr) => {{
				c.pc = pc.offset_from(code) as u32 | MINE;
				c.fp = fp.offset_from(stack) as u32;
				return $e;
			}};
		}
		macro_rules! trap {
			($t:ident) => {
				stop!(Ev::Trap(Trap::$t))
			};
		}
		// stops to find room in the heap. n is how many words the op has
		macro_rules! again {
			($n:expr, $b:expr) => {{
				pc = pc.sub($n);
				stop!(Ev::Heap($b))
			}};
		}
		macro_rules! a {
			() => {
				(w >> 16) as u16 as usize
			};
		}
		macro_rules! b {
			() => {
				(w >> 32) as u16 as usize
			};
		}
		macro_rules! c {
			() => {
				(w >> 48) as usize
			};
		}
		macro_rules! top {
			($w:expr) => {
				($w >> 32) as usize
			};
		}
		macro_rules! r {
			($i:expr) => {
				*fp.add($i)
			};
		}
		macro_rules! v {
			($i:expr) => {
				*(fp.add($i) as *mut Un128)
			};
		}
		macro_rules! word {
			() => {{
				let w = *pc;
				pc = pc.add(1);
				w
			}};
		}
		macro_rules! tick {
			() => {
				let t = c.ticks.load(Ordering::Relaxed);
				if t != c.seen {
					c.seen = t;
					stop!(Ev::Tick);
				}
			};
		}
		macro_rules! jump {
			($t:expr) => {{
				let t = code.add($t);
				let back = t < pc;
				pc = t;
				if back {
					tick!();
				}
			}};
		}
		// goes to the func whose code is at $t, with its frame at $f
		macro_rules! enter {
			($t:expr, $f:expr) => {{
				let t = code.add($t);
				pc = t.add(1);
				let mut f: *mut u64 = $f;
				let h = *t;
				let size = (h >> 48) as usize;
				if f.add(size) > end {
					let at = f.offset_from(stack) as usize;
					if !c.grow_stack(at + size) {
						trap!(Stack);
					}
					stack = c.stack.as_mut_ptr();
					end = stack.add(c.stack.len());
					f = stack.add(at);
				}
				for i in (h >> 16) as u16 as usize..(h >> 32) as u16 as usize {
					*f.add(i) = 0;
				}
				fp = f;
				tick!();
			}};
		}
		macro_rules! push {
			() => {
				if !c.push_frame(Frame { pc: pc.offset_from(code) as u32 | MINE, fp: fp.offset_from(stack) as u32, inst: c.inst }) {
					trap!(Stack);
				}
			};
		}
		macro_rules! ret {
			() => {{
				let f = c.frames.pop().unwrap_unchecked();
				if (f.inst ^ c.inst) | ((f.pc ^ MINE) & TOP) != 0 {
					if f.inst == HOST_INST {
						stop!(Ev::Done);
					}
					if (f.pc ^ MINE) & TOP != 0 {
						c.goes(f);
						return Ev::Go;
					}
					c.inst = f.inst;
					enter_inst!();
				}
				// the two do the same with a place, so a test wouldn't see it
				if cfg!(feature = "mix") {
					assert!((f.pc ^ MINE) & TOP == 0);
				}
				fp = stack.add(f.fp as usize);
				pc = code.add((f.pc & !TOP) as usize);
			}};
		}
		// calls func $f, wherever it is. A tail call to the host is as any other, as there's a return after it
		macro_rules! call {
			($f:expr, $a:expr, $tail:expr) => {{
				let f = *c.funcs.as_ptr().add($f as usize);
				let args: *mut u64 = fp.add($a);
				if f.inst == HOST_INST {
					stop!(Ev::Host(f.at, args.offset_from(stack) as u32));
				}
				if !$tail {
					push!();
				}
				if (f.at ^ MINE) & TOP != 0 {
					if $tail {
						core::ptr::copy(args, fp, c.arg_slots(f.ty));
					}
					let to = if $tail { fp } else { args };
					c.goes(Frame { pc: f.at, fp: to.offset_from(stack) as u32, inst: f.inst });
					return Ev::Go;
				}
				let at = (f.at & !TOP) as usize;
				if f.inst != c.inst {
					c.inst = f.inst;
					enter_inst!();
				}
				if $tail {
					core::ptr::copy(args, fp, (*code.add(at) >> 16) as u16 as usize);
				}
				enter!(at, if $tail { fp } else { args });
			}};
		}
		macro_rules! indirect {
			($tail:expr) => {{
				let x = word!();
				let i = if c!() != 0 { r!(b!()) } else { r!(b!()) as u32 as u64 };
				let t = &c.tables[((&*inst).tables)[x as u32 as usize] as usize];
				let Some(&f) = t.items.get(i as usize) else { trap!(Undefined) };
				if f == 0 {
					trap!(Uninitialized);
				}
				let want = ((&*inst).types)[top!(x)];
				if !c.types.sub_type(c.funcs[f as usize - 1].ty, want) {
					trap!(Signature);
				}
				call!(f - 1, a!(), $tail);
			}};
		}
		macro_rules! reference {
			($tail:expr) => {{
				let f = r!(b!()) as u32;
				if f == 0 {
					trap!(Null);
				}
				call!(f - 1, a!(), $tail);
			}};
		}
		// a compare & its branch, with y from a slot or from the op itself
		macro_rules! cmp {
			($t:ty, $o:tt) => {
				r!(a!()) = (r!(b!()) as $t $o r!(c!()) as $t) as u64
			};
		}
		macro_rules! cmpi {
			($t:ty, $o:tt) => {
				r!(a!()) = (r!(b!()) as $t $o c!() as i16 as $t) as u64
			};
		}
		macro_rules! br {
			($t:ty, $o:tt) => {{
				let t = word!();
				if r!(a!()) as $t $o r!(b!()) as $t {
					jump!(top!(t));
				}
			}};
		}
		macro_rules! bri {
			($t:ty, $o:tt) => {{
				let t = word!();
				if r!(a!()) as $t $o b!() as i16 as $t {
					jump!(top!(t));
				}
			}};
		}
		macro_rules! ar {
			($t:ty, $f:expr) => {{
				let f = $f;
				let v: $t = f(r!(b!()) as $t, r!(c!()) as $t);
				r!(a!()) = v as u64;
			}};
		}
		macro_rules! ari {
			($t:ty, $f:expr) => {{
				let f = $f;
				let v: $t = f(r!(b!()) as $t, c!() as i16 as $t);
				r!(a!()) = v as u64;
			}};
		}
		macro_rules! div {
			($t:ty, $u:ty, $f:ident) => {{
				let (x, y) = (r!(b!()) as $t, r!(c!()) as $t);
				if y == 0 {
					trap!(DivideByZero);
				}
				let Some(v) = x.$f(y) else { trap!(Overflow) };
				r!(a!()) = v as $u as u64;
			}};
		}
		macro_rules! rem {
			($t:ty, $u:ty) => {{
				let (x, y) = (r!(b!()) as $t, r!(c!()) as $t);
				if y == 0 {
					trap!(DivideByZero);
				}
				r!(a!()) = x.wrapping_rem(y) as $u as u64;
			}};
		}
		macro_rules! fl {
			($o:tt) => {
				r!(a!()) = (f64::from_bits(r!(b!())) $o f64::from_bits(r!(c!()))).to_bits()
			};
		}
		macro_rules! fcmp {
			($o:tt) => {
				r!(a!()) = (f64::from_bits(r!(b!())) $o f64::from_bits(r!(c!()))) as u64
			};
		}
		// $s: how to get a value from a pointer. Offset & address are 33 bits at most together
		macro_rules! at {
			($addr:expr, $off:expr, $n:expr) => {{
				let e = $addr as u32 as usize + $off;
				if e + $n > mlen {
					trap!(Memory);
				}
				mem.add(e)
			}};
		}
		macro_rules! ld {
			($off:expr, $t:ty, $x:ty) => {{
				let p = at!(r!(b!()), $off, size_of::<$t>());
				r!(a!()) = (p as *const $t).read_unaligned() as $x as u64;
			}};
		}
		macro_rules! st {
			($off:expr, $t:ty) => {{
				let p = at!(r!(a!()), $off, size_of::<$t>());
				(p as *mut $t).write_unaligned(r!(b!()) as $t);
			}};
		}
		macro_rules! ld128 {
			($off:expr) => {{
				let p = at!(r!(b!()), $off, 16);
				v!(a!()) = *(p as *const Un128);
			}};
		}
		macro_rules! st128 {
			($off:expr) => {{
				let p = at!(r!(a!()), $off, 16);
				*(p as *mut Un128) = v!(b!());
			}};
		}
		// where a struct's field is
		macro_rules! field {
			($r:expr, $n:expr) => {{
				let r = $r as u32;
				if r == 0 {
					trap!(Null);
				}
				c.heap.at(r).add(c_of(w) * $n)
			}};
		}
		macro_rules! sg {
			($t:ty, $x:ty) => {{
				let p = field!(r!(b!()), size_of::<$t>());
				r!(a!()) = *(p as *const $t) as $x as u64;
			}};
		}
		macro_rules! ss {
			($t:ty) => {{
				let c = c_of(w);
				let _ = c;
				let p = field!(r!(a!()), size_of::<$t>());
				*(p as *mut $t) = r!(b!()) as $t;
			}};
		}
		macro_rules! item {
			($r:expr, $i:expr, $n:expr) => {{
				let (r, i) = ($r as u32, $i as u32);
				if r == 0 {
					trap!(Null);
				}
				if i >= c.heap.len(r) {
					trap!(Array);
				}
				c.heap.at(r).add(8 + i as usize * $n)
			}};
		}
		macro_rules! ag {
			($t:ty, $x:ty) => {{
				let p = item!(r!(b!()), r!(c!()), size_of::<$t>());
				r!(a!()) = *(p as *const $t) as $x as u64;
			}};
		}
		macro_rules! aset {
			($t:ty) => {{
				let p = item!(r!(a!()), r!(b!()), size_of::<$t>());
				*(p as *mut $t) = r!(c!()) as $t;
			}};
		}
		macro_rules! throw {
			($r:expr) => {{
				let r = $r;
				c.pc = pc.offset_from(code) as u32 | MINE;
				c.fp = fp.offset_from(stack) as u32;
				if !c.unwind(r) {
					return Ev::Thrown;
				}
				if (c.pc ^ MINE) & TOP != 0 {
					return Ev::Go;
				}
				enter_inst!();
				fp = stack.add(c.fp as usize);
				pc = code.add((c.pc & !TOP) as usize);
			}};
		}

		loop {
			w = word!();
			match transmute::<u16, Op>(w as u16) {
				Op::Eq32 => cmp!(u32, ==),
				Op::Ne32 => cmp!(u32, !=),
				Op::LtS32 => cmp!(i32, <),
				Op::GeS32 => cmp!(i32, >=),
				Op::LtU32 => cmp!(u32, <),
				Op::GeU32 => cmp!(u32, >=),
				Op::Eq32I => cmpi!(u32, ==),
				Op::Ne32I => cmpi!(u32, !=),
				Op::LtS32I => cmpi!(i32, <),
				Op::GeS32I => cmpi!(i32, >=),
				Op::LtU32I => cmpi!(u32, <),
				Op::GeU32I => cmpi!(u32, >=),
				Op::Eq64 => cmp!(u64, ==),
				Op::Ne64 => cmp!(u64, !=),
				Op::LtS64 => cmp!(i64, <),
				Op::GeS64 => cmp!(i64, >=),
				Op::LtU64 => cmp!(u64, <),
				Op::GeU64 => cmp!(u64, >=),
				Op::Eq64I => cmpi!(u64, ==),
				Op::Ne64I => cmpi!(u64, !=),
				Op::LtS64I => cmpi!(i64, <),
				Op::GeS64I => cmpi!(i64, >=),
				Op::LtU64I => cmpi!(u64, <),
				Op::GeU64I => cmpi!(u64, >=),
				Op::BrEq32 => br!(u32, ==),
				Op::BrNe32 => br!(u32, !=),
				Op::BrLtS32 => br!(i32, <),
				Op::BrGeS32 => br!(i32, >=),
				Op::BrLtU32 => br!(u32, <),
				Op::BrGeU32 => br!(u32, >=),
				Op::BrEq32I => bri!(u32, ==),
				Op::BrNe32I => bri!(u32, !=),
				Op::BrLtS32I => bri!(i32, <),
				Op::BrGeS32I => bri!(i32, >=),
				Op::BrLtU32I => bri!(u32, <),
				Op::BrGeU32I => bri!(u32, >=),
				Op::BrEq64 => br!(u64, ==),
				Op::BrNe64 => br!(u64, !=),
				Op::BrLtS64 => br!(i64, <),
				Op::BrGeS64 => br!(i64, >=),
				Op::BrLtU64 => br!(u64, <),
				Op::BrGeU64 => br!(u64, >=),
				Op::BrEq64I => bri!(u64, ==),
				Op::BrNe64I => bri!(u64, !=),
				Op::BrLtS64I => bri!(i64, <),
				Op::BrGeS64I => bri!(i64, >=),
				Op::BrLtU64I => bri!(u64, <),
				Op::BrGeU64I => bri!(u64, >=),
				Op::BrIf => {
					if r!(a!()) as u32 != 0 {
						jump!(top!(w));
					}
				}
				Op::BrIfZ => {
					if r!(a!()) as u32 == 0 {
						jump!(top!(w));
					}
				}
				Op::Add32 => ar!(u32, u32::wrapping_add),
				Op::Mul32 => ar!(u32, u32::wrapping_mul),
				Op::And32 => ar!(u32, |x, y| x & y),
				Op::Or32 => ar!(u32, |x, y| x | y),
				Op::Xor32 => ar!(u32, |x, y| x ^ y),
				Op::Shl32 => ar!(u32, u32::wrapping_shl),
				Op::ShrS32 => ar!(u32, |x: u32, y| (x as i32).wrapping_shr(y) as u32),
				Op::ShrU32 => ar!(u32, u32::wrapping_shr),
				Op::Add32I => ari!(u32, u32::wrapping_add),
				Op::Mul32I => ari!(u32, u32::wrapping_mul),
				Op::And32I => ari!(u32, |x, y| x & y),
				Op::Or32I => ari!(u32, |x, y| x | y),
				Op::Xor32I => ari!(u32, |x, y| x ^ y),
				Op::Shl32I => ari!(u32, u32::wrapping_shl),
				Op::ShrS32I => ari!(u32, |x: u32, y| (x as i32).wrapping_shr(y) as u32),
				Op::ShrU32I => ari!(u32, u32::wrapping_shr),
				Op::Add64 => ar!(u64, u64::wrapping_add),
				Op::Mul64 => ar!(u64, u64::wrapping_mul),
				Op::And64 => ar!(u64, |x, y| x & y),
				Op::Or64 => ar!(u64, |x, y| x | y),
				Op::Xor64 => ar!(u64, |x, y| x ^ y),
				Op::Shl64 => ar!(u64, |x: u64, y| x.wrapping_shl(y as u32)),
				Op::ShrS64 => ar!(u64, |x: u64, y| (x as i64).wrapping_shr(y as u32) as u64),
				Op::ShrU64 => ar!(u64, |x: u64, y| x.wrapping_shr(y as u32)),
				Op::Add64I => ari!(u64, u64::wrapping_add),
				Op::Mul64I => ari!(u64, u64::wrapping_mul),
				Op::And64I => ari!(u64, |x, y| x & y),
				Op::Or64I => ari!(u64, |x, y| x | y),
				Op::Xor64I => ari!(u64, |x, y| x ^ y),
				Op::Shl64I => ari!(u64, |x: u64, y| x.wrapping_shl(y as u32)),
				Op::ShrS64I => ari!(u64, |x: u64, y| (x as i64).wrapping_shr(y as u32) as u64),
				Op::ShrU64I => ari!(u64, |x: u64, y| x.wrapping_shr(y as u32)),
				Op::Sub32 => ar!(u32, u32::wrapping_sub),
				Op::DivS32 => div!(i32, u32, checked_div),
				Op::DivU32 => div!(u32, u32, checked_div),
				Op::RemS32 => rem!(i32, u32),
				Op::RemU32 => rem!(u32, u32),
				Op::Sub64 => ar!(u64, u64::wrapping_sub),
				Op::DivS64 => div!(i64, u64, checked_div),
				Op::DivU64 => div!(u64, u64, checked_div),
				Op::RemS64 => rem!(i64, u64),
				Op::RemU64 => rem!(u64, u64),
				Op::AddF => fl!(+),
				Op::SubF => fl!(-),
				Op::MulF => fl!(*),
				Op::DivF => fl!(/),
				Op::EqF => fcmp!(==),
				Op::NeF => fcmp!(!=),
				Op::LtF => fcmp!(<),
				Op::LeF => fcmp!(<=),
				Op::ExtS => r!(a!()) = r!(b!()) as i32 as i64 as u64,
				Op::ExtU => r!(a!()) = r!(b!()) as u32 as u64,
				Op::Un => match num::un(c!() as u8, r!(b!())) {
					Ok(v) => r!(a!()) = v,
					Err(t) => stop!(Ev::Trap(t)),
				},
				Op::Bin => {
					let o = word!();
					r!(a!()) = num::bin(o as u8, r!(b!()), r!(c!()));
				}
				Op::Copy => r!(a!()) = r!(b!()),
				Op::Copy2 => v!(a!()) = v!(b!()),
				Op::Const32 => r!(a!()) = w >> 32,
				Op::Const64 => r!(a!()) = word!(),
				Op::Const128 => {
					r!(a!()) = word!();
					r!(a!() + 1) = word!();
				}
				Op::Select => {
					let k = word!();
					r!(a!()) = if r!(k as u16 as usize) as u32 != 0 { r!(b!()) } else { r!(c!()) };
				}
				Op::Select2 => {
					let k = word!();
					v!(a!()) = if r!(k as u16 as usize) as u32 != 0 { v!(b!()) } else { v!(c!()) };
				}
				// for who can't do what it says: the host, & compiled code. A call here has done it
				Op::Enter => enter!(pc.offset_from(code) as usize - 1, fp),
				Op::Unreachable => trap!(Unreachable),
				Op::Br => jump!(top!(w)),
				Op::BrTable => {
					let i = (r!(a!()) as u32 as usize).min(top!(w));
					jump!(top!(*pc.add(i)));
				}
				Op::Call => {
					push!();
					enter!(top!(w), fp.add(a!()));
				}
				Op::CallI => call!(((&*inst).funcs)[top!(w)], a!(), false),
				Op::CallRef => reference!(false),
				Op::CallInd => indirect!(false),
				Op::Tail => {
					core::ptr::copy(fp.add(a!()), fp, (*code.add(top!(w)) >> 16) as u16 as usize);
					enter!(top!(w), fp);
				}
				Op::TailI => call!(((&*inst).funcs)[top!(w)], a!(), true),
				Op::TailRef => reference!(true),
				Op::TailInd => indirect!(true),
				Op::Ret1 => {
					*fp = r!(a!());
					ret!();
				}
				Op::RetN => {
					core::ptr::copy(fp.add(a!()), fp, b!());
					ret!();
				}
				Op::GGet => r!(a!()) = *globals.add(top!(w)),
				Op::GSet => *globals.add(top!(w)) = r!(a!()),
				Op::GGetI => r!(a!()) = c.gslots[((&*inst).gslot)[top!(w)] as usize],
				Op::GSetI => c.gslots[((&*inst).gslot)[top!(w)] as usize] = r!(a!()),
				Op::G128 => {
					let g = c.gslots.as_mut_ptr().add(((&*inst).gslot)[word!() as usize] as usize) as *mut Un128;
					if c!() == 0 { v!(a!()) = *g } else { *g = v!(a!()) }
				}
				Op::L8U => ld!(c!(), u8, u64),
				Op::L8S => ld!(c!(), i8, u32),
				Op::L8S64 => ld!(c!(), i8, i64),
				Op::L16U => ld!(c!(), u16, u64),
				Op::L16S => ld!(c!(), i16, u32),
				Op::L16S64 => ld!(c!(), i16, i64),
				Op::L32 => ld!(c!(), u32, u64),
				Op::L32S64 => ld!(c!(), i32, i64),
				Op::L64 => ld!(c!(), u64, u64),
				Op::L128 => ld128!(c!()),
				Op::S8 => st!(c!(), u8),
				Op::S16 => st!(c!(), u16),
				Op::S32 => st!(c!(), u32),
				Op::S64 => st!(c!(), u64),
				Op::S128 => st128!(c!()),
				Op::L8UFar => ld!(word!() as usize, u8, u64),
				Op::L8SFar => ld!(word!() as usize, i8, u32),
				Op::L8S64Far => ld!(word!() as usize, i8, i64),
				Op::L16UFar => ld!(word!() as usize, u16, u64),
				Op::L16SFar => ld!(word!() as usize, i16, u32),
				Op::L16S64Far => ld!(word!() as usize, i16, i64),
				Op::L32Far => ld!(word!() as usize, u32, u64),
				Op::L32S64Far => ld!(word!() as usize, i32, i64),
				Op::L64Far => ld!(word!() as usize, u64, u64),
				Op::L128Far => ld128!(word!() as usize),
				Op::S8Far => st!(word!() as usize, u8),
				Op::S16Far => st!(word!() as usize, u16),
				Op::S32Far => st!(word!() as usize, u32),
				Op::S64Far => st!(word!() as usize, u64),
				Op::S128Far => st128!(word!() as usize),
				Op::MemX => {
					let (off, m) = (word!(), word!());
					let k = c!();
					const LOG: [u32; 15] = [0, 0, 0, 1, 1, 1, 2, 2, 3, 4, 0, 1, 2, 3, 4];
					let Some(p) = far(c, inst, r!(if k < 10 { b!() } else { a!() }), off, m, 1 << LOG[k]) else { trap!(Memory) };
					let to = fp.add(a!());
					// SAFETY: only x86_64, where any address is fine for a load
					match k {
						1 => *to = *p as i8 as u32 as u64,
						2 => *to = *p as i8 as u64,
						4 => *to = (p as *const i16).read_unaligned() as u32 as u64,
						5 => *to = (p as *const i16).read_unaligned() as u64,
						7 => *to = (p as *const i32).read_unaligned() as u64,
						0..10 => {
							let mut v = 0u128;
							core::ptr::copy_nonoverlapping(p, &mut v as *mut u128 as *mut u8, 1 << LOG[k]);
							*to = v as u64;
							if k == 9 {
								*to.add(1) = (v >> 64) as u64;
							}
						}
						_ => core::ptr::copy_nonoverlapping(fp.add(b!()) as *const u8, p, 1 << LOG[k]),
					}
				}
				Op::MemSize => {
					let m = &c.mems[((&*inst).mems)[top!(w)] as usize];
					r!(a!()) = (m.len / crate::core::PAGE) as u64;
				}
				Op::MemGrow => {
					let m = ((&*inst).mems)[word!() as usize];
					let n = if c.mems[m as usize].ty.wide { r!(b!()) } else { r!(b!()) as u32 as u64 };
					stop!(Ev::Memory(m, n, fp.add(a!()).offset_from(stack) as u32));
				}
				Op::StructNew | Op::StructZero => {
					if let Err(n) = bulk::structure(c, fp.add(a!()), top!(w) as u32, w as u16 == Op::StructZero as u16) {
						again!(1, n);
					}
				}
				Op::G8U => sg!(u8, u64),
				Op::G8S => sg!(i8, u32),
				Op::G16U => sg!(u16, u64),
				Op::G16S => sg!(i16, u32),
				Op::G32 => sg!(u32, u64),
				Op::G64 => sg!(u64, u64),
				Op::G128S => {
					let p = field!(r!(b!()), 8);
					get(p, 4, fp.add(a!()));
				}
				Op::P8 => ss!(u8),
				Op::P16 => ss!(u16),
				Op::P32 => ss!(u32),
				Op::P64 => ss!(u64),
				Op::P128 => {
					let p = field!(r!(a!()), 8);
					put(p, 4, fp.add(b!()));
				}
				Op::A8U => ag!(u8, u64),
				Op::A8S => ag!(i8, u32),
				Op::A16U => ag!(u16, u64),
				Op::A16S => ag!(i16, u32),
				Op::A32 => ag!(u32, u64),
				Op::A64 => ag!(u64, u64),
				Op::A128 => {
					let p = item!(r!(b!()), r!(c!()), 16);
					get(p, 4, fp.add(a!()));
				}
				Op::W8 => aset!(u8),
				Op::W16 => aset!(u16),
				Op::W32 => aset!(u32),
				Op::W64 => aset!(u64),
				Op::W128 => {
					let p = item!(r!(a!()), r!(b!()), 16);
					put(p, 4, fp.add(c!()));
				}
				Op::ALen => {
					let r = r!(b!()) as u32;
					if r == 0 {
						trap!(Null);
					}
					r!(a!()) = c.heap.len(r) as u64;
				}
				Op::Cast => {
					let t = word!();
					if !c.is(r!(a!()) as u32, b!() != 0, t as u32, &*inst) {
						trap!(Cast);
					}
				}
				Op::Test => {
					let t = word!();
					r!(a!()) = c.is(r!(b!()) as u32, c!() != 0, t as u32, &*inst) as u64;
				}
				Op::BrCast => {
					let t = word!();
					if c.is(r!(a!()) as u32, b!() & 1 != 0, t as u32, &*inst) != (b!() & 2 != 0) {
						jump!(top!(t));
					}
				}
				Op::NonNull => {
					if r!(a!()) as u32 == 0 {
						trap!(Null);
					}
				}
				Op::I31New => r!(a!()) = ((r!(b!()) as u32) << 1 | 1) as u64,
				Op::I31S | Op::I31U => {
					let v = r!(b!()) as u32;
					if v == 0 {
						trap!(NullI31);
					}
					r!(a!()) = if w as u16 == Op::I31S as u16 { (v as i32 >> 1) as u32 } else { v >> 1 } as u64;
				}
				Op::RefFunc => r!(a!()) = ((&*inst).funcs)[top!(w)] as u64 + 1,
				Op::TGet => {
					let t = &c.tables[((&*inst).tables)[c!()] as usize];
					let Some(&v) = t.items.get(r!(b!()) as usize) else { trap!(Table) };
					r!(a!()) = v as u64;
				}
				Op::TSet => {
					let t = &mut c.tables[((&*inst).tables)[c!()] as usize];
					let Some(p) = t.items.get_mut(r!(a!()) as usize) else { trap!(Table) };
					*p = r!(b!()) as u32;
				}
				Op::TGrow => stop!(Ev::Table(((&*inst).tables)[b!()], fp.add(a!()).offset_from(stack) as u32)),
				Op::Throw => {
					let r = match bulk::exception(c, fp.add(a!()), ((&*inst).tags)[top!(w)]) {
						Ok(r) => r,
						Err(n) => again!(1, n),
					};
					throw!(r);
				}
				Op::ThrowRef => {
					let r = r!(a!()) as u32;
					if r == 0 {
						trap!(Null);
					}
					throw!(r);
				}
				Op::Simd => {
					let x = word!();
					let o = x as u16;
					// one that takes a number may be of the last slot there is, so only that is read
					let one = |i: usize| *fp.add(i) as u128;
					let two = |i: usize| (*(fp.add(i) as *const Un128)).0;
					let (p, q, z) = match o {
						15..=20 => (one(b!()), 0, 0),
						21..=34 | 107..=109 | 139..=141 | 171..=173 | 203..=205 => (two(b!()), one(c!()), 0),
						82 | 0x105..=0x10c | 0x113 => (two(b!()), two(c!()), two((x >> 16) as u16 as usize)),
						_ => (two(b!()), two(c!()), 0),
					};
					let v = simd::op(o, p, q, z, top!(x) as u32);
					if matches!(o, 21 | 22 | 24 | 25 | 27 | 29 | 31 | 33 | 83 | 99 | 100 | 131 | 132 | 163 | 164 | 195 | 196) {
						r!(a!()) = v as u64;
					} else {
						v!(a!()) = Un128(v);
					}
				}
				Op::Shuffle => {
					let (x, y) = (word!(), word!());
					let lanes = (x as u128 | (y as u128) << 64).to_le_bytes();
					v!(a!()) = Un128(simd::shuffle(v!(b!()).0, v!(c!()).0, lanes));
				}
				Op::SimdMem => {
					let (off, m) = (word!(), word!());
					let (o, lane) = ((m >> 48) as u16, (m >> 40) as u8 as u32);
					let log = match o {
						1..=6 | 10 | 93 => 3,
						7..=9 => o as u32 - 7,
						92 => 2,
						84..=87 => o as u32 - 84,
						_ => o as u32 - 88,
					};
					let Some(p) = far(c, inst, r!(b!()), off, m, 1 << log) else { trap!(Memory) };
					if (88..92).contains(&o) {
						let v = simd::lane(v!(c!()).0, log, lane);
						core::ptr::copy_nonoverlapping(&v as *const u64 as *const u8, p, 1 << log);
					} else {
						let mut v = 0u64;
						core::ptr::copy_nonoverlapping(p, &mut v as *mut u64 as *mut u8, 1 << log);
						let v = if (84..88).contains(&o) { simd::set_lane(v!(c!()).0, log, lane, v) } else { simd::loaded(o, v) };
						v!(a!()) = Un128(v);
					}
				}
				Op::Misc => {
					let x = word!();
					match bulk::misc(c, fp.add(a!()), b!() as u16, x) {
						Ok(()) => {}
						Err(Stop::Trap(t)) => stop!(Ev::Trap(t)),
						Err(Stop::Heap(n)) => again!(2, n),
					}
				}
			}
		}
	}
}

fn c_of(w: u64) -> usize {
	(w >> 48) as usize
}

// 16 bytes at any address, as slots are 8 long
#[derive(Clone, Copy)]
#[repr(C, packed)]
struct Un128(u128);
