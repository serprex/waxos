// Ops on many bytes, elements or items at once
use crate::Trap;
use crate::code::Misc;
use crate::core::{Core, put};
use crate::module::Init;
use crate::types::{Comp, Storage};

pub enum Stop {
	Trap(Trap),
	// the heap needs room for this many bytes. Then the op is done again
	Heap(usize),
}

impl From<Trap> for Stop {
	fn from(t: Trap) -> Stop {
		Stop::Trap(t)
	}
}

// Whether n from at are within len
fn fits(at: u64, n: u64, len: usize) -> bool {
	at.checked_add(n).is_some_and(|e| e <= len as u64)
}

// Bytes of an array of n with elements of 1 << log
fn size(n: u32, log: u32) -> Result<usize, Stop> {
	let b = 8 + ((n as usize) << log);
	if b > 1 << 31 { Err(Trap::HeapFull.into()) } else { Ok(b) }
}

// SAFETY: a is where the op's args are, & code was checked, so they're of the right types
pub unsafe fn misc(c: &mut Core, a: *mut u64, op: u16, imm: u64) -> Result<(), Stop> {
	let (x, y) = (imm as u32 as usize, (imm >> 32) as usize);
	let i = c.inst as usize;
	let arg = |n: usize| unsafe { *a.add(n) };
	let arg32 = |n: usize| unsafe { *a.add(n) } as u32;
	// an address of a memory or table that may have 64 bit ones
	let wide = |n: usize, w: bool| if w { arg(n) } else { arg32(n) as u64 };
	// SAFETY: compile.rs only writes these
	match unsafe { core::mem::transmute::<u16, Misc>(op) } {
		Misc::MemInit => {
			let inst = &c.insts[i];
			let m = &mut c.mems[inst.mems[y] as usize];
			let (to, from, n) = (wide(0, m.ty.wide), arg32(1) as u64, arg32(2) as u64);
			let b: &[u8] = if inst.datas[x] { &[] } else { &inst.m.datas[x].bytes };
			if !fits(to, n, m.len) || !fits(from, n, b.len()) {
				return Err(Trap::Memory.into());
			}
			m.data()[to as usize..][..n as usize].copy_from_slice(&b[from as usize..][..n as usize]);
		}
		Misc::DataDrop => c.insts[i].datas[x] = true,
		Misc::MemCopy => {
			let inst = &c.insts[i];
			let (p, q) = (inst.mems[x] as usize, inst.mems[y] as usize);
			let (w, v) = (c.mems[p].ty.wide, c.mems[q].ty.wide);
			let (to, from, n) = (wide(0, w), wide(1, v), wide(2, w && v));
			if !fits(to, n, c.mems[p].len) || !fits(from, n, c.mems[q].len) {
				return Err(Trap::Memory.into());
			}
			// SAFETY: both are in bounds
			unsafe { core::ptr::copy(c.mems[q].ptr.add(from as usize), c.mems[p].ptr.add(to as usize), n as usize) };
		}
		Misc::MemFill => {
			let m = &mut c.mems[c.insts[i].mems[x] as usize];
			let (to, n) = (wide(0, m.ty.wide), wide(2, m.ty.wide));
			if !fits(to, n, m.len) {
				return Err(Trap::Memory.into());
			}
			m.data()[to as usize..][..n as usize].fill(arg(1) as u8);
		}
		Misc::TableInit => {
			let inst = &c.insts[i];
			let t = &mut c.tables[inst.tables[y] as usize];
			let (to, from, n) = (wide(0, t.ty.wide), arg32(1) as u64, arg32(2) as u64);
			let e = &inst.elems[x];
			if !fits(to, n, t.items.len()) || !fits(from, n, e.len()) {
				return Err(Trap::Table.into());
			}
			t.items[to as usize..][..n as usize].copy_from_slice(&e[from as usize..][..n as usize]);
		}
		Misc::ElemDrop => c.insts[i].elems[x] = Default::default(),
		Misc::TableCopy => {
			let inst = &c.insts[i];
			let (p, q) = (inst.tables[x] as usize, inst.tables[y] as usize);
			let (w, v) = (c.tables[p].ty.wide, c.tables[q].ty.wide);
			let (to, from, n) = (wide(0, w), wide(1, v), wide(2, w && v));
			if !fits(to, n, c.tables[p].items.len()) || !fits(from, n, c.tables[q].items.len()) {
				return Err(Trap::Table.into());
			}
			let (to, from) = (to as usize, from as usize..(from + n) as usize);
			if p == q {
				c.tables[p].items.copy_within(from, to);
			} else {
				let [p, q] = c.tables.get_disjoint_mut([p, q]).unwrap();
				p.items[to..][..n as usize].copy_from_slice(&q.items[from]);
			}
		}
		Misc::TableSize => unsafe { *a = c.tables[c.insts[i].tables[x] as usize].items.len() as u64 },
		Misc::TableFill => {
			let t = &mut c.tables[c.insts[i].tables[x] as usize];
			let (to, n) = (wide(0, t.ty.wide), wide(2, t.ty.wide));
			if !fits(to, n, t.items.len()) {
				return Err(Trap::Table.into());
			}
			t.items[to as usize..][..n as usize].fill(arg32(1));
		}
		m => return unsafe { array(c, a, m, x, y) },
	}
	Ok(())
}

unsafe fn array(c: &mut Core, a: *mut u64, op: Misc, x: usize, y: usize) -> Result<(), Stop> {
	let i = c.inst as usize;
	let ty = c.insts[i].types[x];
	let log = c.types.types[ty as usize].size;
	let two = (log == 4) as usize;
	let arg = |n: usize| unsafe { *a.add(n) } as u32;
	// n elements at `at` in array r
	let range = |c: &Core, r: u32, at: u32, n: u32| {
		if r == 0 {
			return Err(Trap::Null);
		}
		if !fits(at as u64, n as u64, c.heap.len(r) as usize) {
			return Err(Trap::Array);
		}
		// SAFETY: it's in the array, or right at its end
		Ok(unsafe { c.heap.at(r).add(8 + ((at as usize) << log)) })
	};
	let new = |c: &mut Core, n: u32| {
		let b = size(n, log)?;
		c.heap.alloc(b, ty, n).ok_or(Stop::Heap(b))
	};
	unsafe {
		match op {
			Misc::ArrayNew => {
				let n = arg(1 + two);
				let r = new(c, n)?;
				fill(c.heap.at(r).add(8), log, a, n);
				*a = r as u64;
			}
			Misc::ArrayZero => {
				let n = arg(0);
				let r = new(c, n)?;
				c.heap.at(r).add(8).write_bytes(0, (n as usize) << log);
				*a = r as u64;
			}
			Misc::ArrayFixed => {
				let r = new(c, y as u32)?;
				let p = c.heap.at(r).add(8);
				for k in 0..y {
					put(p.add(k << log), log, a.add(k << two));
				}
				*a = r as u64;
			}
			Misc::ArrayData | Misc::ArrayInitData => {
				let init = op == Misc::ArrayInitData;
				let (at, n) = if init { (arg(2), arg(3)) } else { (arg(0), arg(1)) };
				let len = |c: &Core| if c.insts[i].datas[y] { 0 } else { c.insts[i].m.datas[y].bytes.len() };
				if init {
					range(c, arg(0), arg(1), n)?;
				}
				if !fits(at as u64, (n as u64) << log, len(c)) {
					return Err(Trap::Memory.into());
				}
				let r = if init { arg(0) } else { new(c, n)? };
				let to = range(c, r, if init { arg(1) } else { 0 }, n)?;
				if n > 0 {
					let b = &c.insts[i].m.datas[y].bytes[at as usize..][..(n as usize) << log];
					to.copy_from_nonoverlapping(b.as_ptr(), b.len());
				}
				if !init {
					*a = r as u64;
				}
			}
			Misc::ArrayElem | Misc::ArrayInitElem => {
				let init = op == Misc::ArrayInitElem;
				let (at, n) = if init { (arg(2), arg(3)) } else { (arg(0), arg(1)) };
				if init {
					range(c, arg(0), arg(1), n)?;
				}
				if !fits(at as u64, n as u64, c.insts[i].elems[y].len()) {
					return Err(Trap::Table.into());
				}
				let r = if init { arg(0) } else { new(c, n)? };
				let to = range(c, r, if init { arg(1) } else { 0 }, n)? as *mut u32;
				to.copy_from_nonoverlapping(c.insts[i].elems[y].as_ptr().add(at as usize), n as usize);
				if !init {
					*a = r as u64;
				}
			}
			Misc::ArrayFill => {
				let n = arg(3 + two);
				let p = range(c, arg(0), arg(1), n)?;
				fill(p, log, a.add(2), n);
			}
			_ => {
				let (r, s, n) = (arg(0), arg(2), arg(4));
				if r == 0 || s == 0 {
					return Err(Trap::Null.into());
				}
				let (to, from) = (range(c, r, arg(1), n)?, range(c, s, arg(3), n)?);
				core::ptr::copy(from, to, (n as usize) << log);
			}
		}
	}
	Ok(())
}

unsafe fn fill(p: *mut u8, log: u32, v: *const u64, n: u32) {
	unsafe {
		if log == 0 {
			return p.write_bytes(*v as u8, n as usize);
		}
		for i in 0..n as usize {
			put(p.add(i << log), log, v);
		}
	}
}

// Makes a struct with fields from a on, or 0 when they're none
pub unsafe fn structure(c: &mut Core, a: *mut u64, x: u32, zero: bool) -> Result<(), usize> {
	let ty = c.insts[c.inst as usize].types[x as usize];
	let t = &c.types.types[ty as usize];
	let r = c.heap.alloc(t.size as usize, ty, 0).ok_or(t.size as usize)?;
	unsafe {
		let p = c.heap.at(r);
		if zero {
			p.add(8).write_bytes(0, t.size as usize - 8);
		} else {
			let mut v = a;
			for &(at, log) in &t.at {
				put(p.add(at as usize), log, v);
				v = v.add(if log == 4 { 2 } else { 1 });
			}
		}
		*a = r as u64;
	}
	Ok(())
}

// Makes an exception with what's from a on
pub unsafe fn exception(c: &mut Core, a: *const u64, tag: u32) -> Result<u32, usize> {
	let ty = c.tags[tag as usize].obj;
	let t = &c.types.types[ty as usize];
	let r = c.heap.alloc(t.size as usize, ty, 0).ok_or(t.size as usize)?;
	unsafe {
		let p = c.heap.at(r);
		*(p.add(8) as *mut u32) = tag;
		let mut v = a;
		for &(at, log) in &t.at[1..] {
			put(p.add(at as usize), log, v);
			v = v.add(if log == 4 { 2 } else { 1 });
		}
	}
	Ok(r)
}

// An init that needs no code run
pub fn known(i: Init, funcs: &[u32]) -> Option<u64> {
	match i {
		Init::Val(v) => Some(v),
		Init::Func(f) => Some(funcs[f as usize] as u64 + 1),
		Init::Code(_) => None,
	}
}

// The type of an exception's object, for a tag with these params
pub fn holds(params: &Comp) -> alloc::vec::Vec<Storage> {
	let mut v = alloc::vec![Storage::Val(crate::types::ValType::I32)];
	if let Comp::Func(f) = params {
		v.extend(f.params.iter().map(|t| Storage::Val(*t)));
	}
	v
}
