// Runs compiled code. What it & the rest agree on is here: the way in, the reasons it leaves for, & records of where things
// are, as it can't know how Rust lays out Core
use crate::Trap;
use crate::bulk::{self, Stop};
use crate::code::{Catch, Misc};
use crate::core::{Core, FRAMES, Func, Mem, TOP, Table};
use crate::run::Ev;
use crate::types::{Comp, HOST};
use alloc::vec::Vec;

// What a compiler made of a module
pub struct Native {
	// where all compiled code is. A place is bytes from here, with the top bit set
	pub area: *const u8,
	// the place where this module's code starts, which has the way in
	pub enter: u32,
	// a place for each of its own funcs, or 0 when the interpreter is to run it
	pub starts: Vec<u32>,
	// by the u32 before a place
	pub(crate) scopes: Vec<Scope>,
}

// A func, or a try in one
pub(crate) struct Scope {
	pub func: u32,
	// how many the func's frame has
	pub slots: u32,
	// the one around it, if it's a try
	pub around: Option<u32>,
	// their targets are places
	pub catches: Vec<Catch>,
}

// SAFETY: code that can be run never changes
unsafe impl Send for Native {}
unsafe impl Sync for Native {}

impl Native {
	pub(crate) fn scope(&self, place: u32) -> &Scope {
		// SAFETY: each place has its scope before it
		let n = unsafe { (self.area.add((place & !TOP) as usize - 4) as *const u32).read_unaligned() };
		&self.scopes[n as usize]
	}
	// What catches an exception thrown at a place, if it's one that f says
	pub(crate) fn catches(&self, place: u32, f: impl Fn(&Catch) -> bool) -> Option<&Catch> {
		let mut s = self.scope(place);
		loop {
			if let Some(c) = s.catches.iter().find(|c| f(c)) {
				return Some(c);
			}
			s = &self.scopes[s.around? as usize];
		}
	}
}

#[repr(C)]
struct Context {
	area: *const u8,
	stack: *mut u64,
	end: *mut u64,
	// one before the end, as each func looks if a call it makes has room
	fend: *const crate::core::Frame,
	ftop: *mut crate::core::Frame,
	heap: *mut u8,
	funcs: *const Func,
	gslots: *mut u64,
	insts: *const Instance,
	ticks: *const u64,
	seen: u64,
	tables: *const Span,
	mems: *const Span,
	place: u32,
	fp: u32,
	inst: u32,
	args: [u64; 3],
	free: *mut u32,
	types: *const Type,
}

// What a cast looks at
#[repr(C)]
struct Type {
	supers: *const u32,
	count: u32,
	// 0 a func, 1 a struct, 2 an array, 3 the host's, which is neither
	kind: u32,
}

#[derive(Clone, Copy)]
#[repr(C)]
struct Span {
	at: *mut u8,
	len: usize,
}
const NONE: Span = Span { at: core::ptr::null_mut(), len: 0 };

#[repr(C, align(128))]
struct Instance {
	number: u64,
	mem: Span,
	types: *const u32,
	funcs: *const u32,
	tables: *const u32,
	mems: *const u32,
	gslot: *const u32,
	tags: *const u32,
	globals: *mut u64,
}

// These have to be right whenever compiled code is entered. Core changes them where what they're about moves
#[derive(Default)]
pub struct Records {
	insts: Vec<Instance>,
	tables: Vec<Span>,
	mems: Vec<Span>,
	// where Core's gslots were
	gslots: usize,
	types: Vec<Type>,
}

// SAFETY: they're only read along with the Core they're of
unsafe impl Send for Records {}
unsafe impl Sync for Records {}

fn set(v: &mut Vec<Span>, i: usize, s: Span) {
	if i >= v.len() {
		v.resize(i + 1, NONE);
	}
	v[i] = s;
}

impl Core {
	// After memory i is made or grows
	pub fn mem_moved(&mut self, i: usize) {
		let Mem { ptr, len, .. } = self.mems[i];
		let s = Span { at: ptr, len };
		set(&mut self.records.mems, i, s);
		for (r, n) in self.records.insts.iter_mut().zip(&self.insts) {
			if n.mems.first() == Some(&(i as u32)) {
				r.mem = s;
			}
		}
	}
	// After table i is made or grows
	pub fn table_moved(&mut self, i: usize) {
		let Table { items, .. } = &mut self.tables[i];
		let s = Span { at: items.as_mut_ptr() as *mut u8, len: items.len() };
		set(&mut self.records.tables, i, s);
	}
	// Adds an instance, that has all but its elems & datas
	pub fn add_inst(&mut self, i: crate::core::Inst) {
		self.records.insts.push(Instance {
			number: self.insts.len() as u64,
			mem: i.mems.first().map_or(NONE, |m| self.records.mems[*m as usize]),
			types: i.tids.as_ptr(),
			funcs: i.funcs.as_ptr(),
			tables: i.tables.as_ptr(),
			mems: i.mems.as_ptr(),
			gslot: i.gslot.as_ptr(),
			tags: i.tags.as_ptr(),
			globals: core::ptr::null_mut(),
		});
		self.insts.push(i);
		// its globals are set at the next way in
		self.records.gslots = 0;
	}
	// Types are only ever added, & where their supers are stays
	fn types_added(&mut self) {
		for (i, t) in self.types.types.iter().enumerate().skip(self.records.types.len()) {
			let kind = match t.sub.comp {
				_ if i as u32 == HOST => 3,
				Comp::Func(_) => 0,
				Comp::Struct(_) => 1,
				Comp::Array(_) => 2,
			};
			self.records.types.push(Type { supers: t.supers.as_ptr(), count: t.supers.len() as u32, kind });
		}
	}
	fn globals_moved(&mut self) {
		let at = self.gslots.as_mut_ptr();
		if self.records.gslots != at as usize {
			self.records.gslots = at as usize;
			for (r, n) in self.records.insts.iter_mut().zip(&self.insts) {
				r.globals = at.wrapping_add(n.gbase as usize);
			}
		}
	}
}

// What compiled code asks for beyond Misc, in jit.wa's order
const STRUCT: u32 = Misc::ArrayInitElem as u32 + 1;
const THROW: u32 = STRUCT + 1;
const THROW_REF: u32 = STRUCT + 2;
const TABLE_GROW: u32 = STRUCT + 3;

// Does an op for compiled code, which goes on at next. None when there's nothing more to it
// SAFETY: as for run, & c is where that code left
#[cfg(target_arch = "x86_64")]
unsafe fn help(c: &mut Core, [op, imm, next]: [u64; 3]) -> Option<Ev> {
	let (x, y) = (imm as u32, imm >> 32);
	let slot = c.fp + (op >> 32) as u32;
	let i = &c.insts[c.inst as usize];
	unsafe {
		let a = c.stack.as_mut_ptr().add(slot as usize);
		let done = match op as u32 {
			o if o & 0xffff == STRUCT => bulk::structure(c, a, i.m.tids[x as usize], o >> 16 != 0).map_err(Stop::Heap),
			THROW | THROW_REF => {
				let r = if op as u32 == THROW { bulk::exception(c, a, i.tags[x as usize]) } else { Ok(*a as u32) };
				match r {
					Ok(0) => Err(Stop::Trap(Trap::Null)),
					Ok(r) => return Some(if c.unwind(r) { Ev::Go } else { Ev::Thrown }),
					Err(n) => Err(Stop::Heap(n)),
				}
			}
			TABLE_GROW => {
				let t = i.tables[x as usize];
				c.pc = next as u32;
				return Some(Ev::Table(t, slot));
			}
			o => {
				let x = if o >= Misc::ArrayNew as u32 { i.m.tids[x as usize] } else { x };
				bulk::misc(c, a, o as u16, x as u64 | y << 32)
			}
		};
		match done {
			Ok(()) => {
				c.pc = next as u32;
				None
			}
			Err(Stop::Trap(t)) => Some(Ev::Trap(t)),
			// & then it's done again
			Err(Stop::Heap(n)) => Some(Ev::Heap(n)),
		}
	}
}

// For tests: enters compiled code of another kind of CPU, given where that starts & the context
#[cfg(feature = "mix")]
pub static mut ELSEWHERE: Option<fn(*const u8, *mut u8) -> u32> = None;

// SAFETY: c's place is in compiled code that was checked, of a module whose Native is right
#[cfg(target_arch = "x86_64")]
pub unsafe fn run(c: &mut Core) -> Ev {
	loop {
		c.globals_moved();
		c.types_added();
		// SAFETY: it stays, as nothing here drops a module
		let n = unsafe { &*(c.insts[c.inst as usize].m.native.as_ref().unwrap() as *const Native) };
		let stack = c.stack.as_mut_ptr_range();
		let frames = c.frames.as_mut_ptr();
		let room = c.frames.capacity().min(FRAMES);
		let mut x = Context {
			area: n.area,
			stack: stack.start,
			end: stack.end,
			fend: frames.wrapping_add(room).wrapping_sub(1),
			ftop: frames.wrapping_add(c.frames.len()),
			heap: c.heap.at(0),
			funcs: c.funcs.as_ptr(),
			gslots: c.gslots.as_mut_ptr(),
			insts: c.records.insts.as_ptr(),
			ticks: c.ticks.as_ptr(),
			seen: c.seen,
			tables: c.records.tables.as_ptr(),
			mems: c.records.mems.as_ptr(),
			place: c.pc,
			fp: c.fp,
			inst: c.inst,
			args: [0; 3],
			free: c.heap.free_cells(),
			types: c.records.types.as_ptr(),
		};
		let why = unsafe {
			let at = n.area.add((n.enter & !TOP) as usize);
			let enter: extern "sysv64" fn(&mut Context) -> u32 = core::mem::transmute(at);
			#[cfg(feature = "mix")]
			let why = match ELSEWHERE {
				Some(f) => {
					// it can't see our stack
					let mut b = alloc::boxed::Box::new(x);
					let why = f(at, &raw mut *b as *mut u8);
					x = *b;
					why
				}
				None => enter(&mut x),
			};
			#[cfg(not(feature = "mix"))]
			let why = enter(&mut x);
			c.frames.set_len(x.ftop.offset_from(frames) as usize);
			why
		};
		(c.pc, c.fp, c.inst) = (x.place, x.fp, x.inst);
		return match why & 0xff {
			// the caller isn't compiled, or is the host
			1 => {
				let f = c.frames.pop().unwrap();
				if c.goes(f) { Ev::Go } else { Ev::Done }
			}
			2 => Ev::Host(x.args[0] as u32, x.args[1] as u32),
			3 => {
				c.seen = c.ticks.load(core::sync::atomic::Ordering::Relaxed);
				Ev::Tick
			}
			4 => {
				let (_, slots) = c.scope(c.inst, c.pc).unwrap();
				if c.frames.len() + 2 > FRAMES || !c.grow_stack(c.fp as usize + slots as usize) {
					return Ev::Trap(Trap::Stack);
				}
				c.frames.reserve(2);
				continue;
			}
			5 => Ev::Memory(x.args[0] as u32, x.args[1], c.fp + x.args[2] as u32),
			6 => Ev::Trap(match why >> 8 {
				0 => Trap::Unreachable,
				1 => Trap::DivideByZero,
				2 => Trap::Overflow,
				3 => Trap::BadConversion,
				4 => Trap::Memory,
				5 => Trap::Table,
				6 => Trap::Array,
				7 => Trap::Undefined,
				8 => Trap::Uninitialized,
				9 => Trap::Signature,
				10 => Trap::Null,
				11 => Trap::NullI31,
				_ => Trap::Cast,
			}),
			// SAFETY: it just left
			8 => match unsafe { help(c, x.args) } {
				Some(e) => e,
				None => continue,
			},
			// the callee isn't compiled, & its caller's frame is pushed
			_ => Ev::Go,
		};
	}
}
#[cfg(not(target_arch = "x86_64"))]
pub unsafe fn run(_: &mut Core) -> Ev {
	unreachable!()
}
