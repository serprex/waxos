// All that running programs change, in one struct. Things in it refer to each other by number, never by address, so a copy
// of it is a program that goes on by itself: that's what fork will be
use crate::Trap;
use crate::code::Catch;
use crate::heap::GcHeap;
use crate::module::{GlobalType, MemType, Mod, TableType};
use crate::native::Records;
use crate::types::*;
use alloc::alloc::{Layout, alloc_zeroed, dealloc};
use alloc::sync::Arc;
use alloc::vec::Vec;
use core::sync::atomic::{AtomicU64, Ordering};

pub const PAGE: usize = 65536;
// the most the stack can grow to, in slots & in frames
const SLOTS: usize = 1 << 21;
pub const FRAMES: usize = 1 << 18;
// in place of an instance's number: a func of the host's, or the frame under the first wasm one
pub const HOST_INST: u32 = !0;
// set in a place that's compiled code. A place without it is one in the code of a module, for the interpreter
pub const TOP: u32 = 1 << 31;

// In tests, spoils what was moved from, so that using it still is seen
pub unsafe fn junk<T>(at: *mut T, n: usize) {
	if cfg!(feature = "mix") {
		unsafe { core::ptr::write_bytes(at, 0xdb, n) };
	}
}

pub struct Mem {
	pub ptr: *mut u8,
	pub len: usize,
	// what's allocated: more than len, so growing a little is quick. It's 0 past len
	room: usize,
	pub ty: MemType,
}

// SAFETY: ptr is only its own
unsafe impl Send for Mem {}

impl Mem {
	fn layout(n: usize) -> Layout {
		// 16 for the end of a load that's all in bounds
		Layout::from_size_align(n, 16).unwrap()
	}
	pub fn new(ty: MemType) -> Option<Mem> {
		let mut m = Mem { ptr: core::ptr::dangling_mut::<u128>() as *mut u8, len: 0, room: 0, ty };
		m.grow((ty.min as usize).checked_mul(PAGE)?).then_some(m)
	}
	pub fn grow(&mut self, len: usize) -> bool {
		if len > self.room {
			// a little extra when it's not the first time
			let more = if self.room == 0 { 0 } else { (self.room / 2).min(1 << 20) };
			for n in [len.saturating_add(more), len] {
				if n > isize::MAX as usize - 16 {
					continue;
				}
				// SAFETY: n isn't 0, & what's copied fits in it
				unsafe {
					let p = alloc_zeroed(Self::layout(n));
					if p.is_null() {
						continue;
					}
					core::ptr::copy_nonoverlapping(self.ptr, p, self.len);
					junk(self.ptr, self.len);
					self.free();
					(self.ptr, self.room, self.len) = (p, n, len);
				}
				return true;
			}
			return false;
		}
		self.len = len;
		true
	}
	fn free(&mut self) {
		if self.room > 0 {
			unsafe { dealloc(self.ptr, Self::layout(self.room)) };
		}
	}
	pub fn data(&mut self) -> &mut [u8] {
		// SAFETY: it has len bytes, & they're borrowed with self
		unsafe { core::slice::from_raw_parts_mut(self.ptr, self.len) }
	}
}

impl Drop for Mem {
	fn drop(&mut self) {
		self.free();
	}
}

pub struct Table {
	pub items: Vec<u32>,
	pub ty: TableType,
}

// compiled code reads these too
#[derive(Clone, Copy)]
#[repr(C)]
pub struct Func {
	pub ty: u32,
	// whose it is, & the place where its code starts. For one of the host's, its number
	pub inst: u32,
	pub at: u32,
}

#[derive(Clone, Copy)]
pub struct Global {
	// where its value is in Core's globals
	pub slot: u32,
	pub ty: GlobalType,
}

#[derive(Clone, Copy)]
pub struct Tag {
	pub ty: u32,
	// the type of its exceptions in the heap: this tag's number, then what it holds
	pub obj: u32,
}

pub struct Inst {
	pub m: Arc<Mod>,
	// what each of the module's types, funcs & so on is in Core
	pub types: Vec<u32>,
	// the types again, by their index in the module, for compiled code
	pub tids: Vec<u32>,
	pub funcs: Vec<u32>,
	pub tables: Vec<u32>,
	pub mems: Vec<u32>,
	pub globals: Vec<u32>,
	// where each global's value is
	pub gslot: Vec<u32>,
	// where those of its own start
	pub gbase: u32,
	pub tags: Vec<u32>,
	// emptied when dropped
	pub elems: Vec<Vec<u32>>,
	pub datas: Vec<bool>,
}

impl Inst {
	pub fn new(m: Arc<Mod>) -> Inst {
		Inst {
			m,
			types: Vec::new(),
			tids: Vec::new(),
			funcs: Vec::new(),
			tables: Vec::new(),
			mems: Vec::new(),
			globals: Vec::new(),
			gslot: Vec::new(),
			gbase: 0,
			tags: Vec::new(),
			elems: Vec::new(),
			datas: Vec::new(),
		}
	}
}

#[derive(Clone, Copy)]
#[repr(C)]
pub struct Frame {
	pub pc: u32,
	pub fp: u32,
	pub inst: u32,
}

pub struct Core {
	pub types: Registry,
	pub funcs: Vec<Func>,
	pub mems: Vec<Mem>,
	pub tables: Vec<Table>,
	pub globals: Vec<Global>,
	pub gslots: Vec<u64>,
	pub tags: Vec<Tag>,
	pub insts: Vec<Inst>,
	pub heap: GcHeap,
	pub stack: Vec<u64>,
	// who called whom. The one running now is in the 3 after it
	pub frames: Vec<Frame>,
	pub pc: u32,
	pub fp: u32,
	pub inst: u32,
	// the host is called with its args here, & nothing above them is in use. Not while wasm runs
	pub top: u32,
	// the tick counter, & what it was when we last looked
	pub ticks: Arc<AtomicU64>,
	pub seen: u64,
	pub records: Records,
}

impl Core {
	pub fn new(ticks: Arc<AtomicU64>) -> Core {
		Core {
			types: Registry::new(),
			funcs: Vec::new(),
			mems: Vec::new(),
			tables: Vec::new(),
			globals: Vec::new(),
			gslots: Vec::new(),
			tags: Vec::new(),
			insts: Vec::new(),
			heap: GcHeap::new(),
			stack: Vec::new(),
			frames: Vec::new(),
			pc: 0,
			fp: 0,
			inst: HOST_INST,
			top: 0,
			seen: ticks.load(Ordering::Relaxed),
			ticks,
			records: Records::default(),
		}
	}

	// Has room for that many slots on the stack
	#[cold]
	pub fn grow_stack(&mut self, n: usize) -> bool {
		if n > SLOTS {
			return false;
		}
		if n > self.stack.len() {
			let to = (self.stack.len() * 2).max(n).clamp(2048, SLOTS);
			if self.stack.try_reserve_exact(to - self.stack.len()).is_err() {
				return false;
			}
			self.stack.resize(to, 0);
		}
		true
	}
	#[inline(always)]
	pub fn push_frame(&mut self, f: Frame) -> bool {
		if self.frames.len() >= FRAMES {
			return false;
		}
		self.frames.push(f);
		true
	}

	// Which of a module's funcs has its code at pc
	pub fn body_at(m: &Mod, pc: u32) -> Option<usize> {
		let i = m.bodies.partition_point(|b| b.start <= pc).checked_sub(1)?;
		(pc <= m.bodies[i].end).then_some(i)
	}

	// Which of an instance's own funcs a place is in, & how many slots its frame has
	pub fn scope(&self, inst: u32, place: u32) -> Option<(u32, u32)> {
		let m = &self.insts[inst as usize].m;
		if let (Some(n), true) = (&m.native, place & TOP != 0) {
			let s = n.scope(place);
			return Some((s.func, s.slots));
		}
		let b = Self::body_at(m, place & !TOP)?;
		Some((b as u32, (m.code[m.bodies[b].start as usize] >> 48) as u32))
	}
	// Goes on at a frame that was popped, unless it's the host's
	pub fn goes(&mut self, f: Frame) -> bool {
		if f.inst != HOST_INST {
			(self.pc, self.fp, self.inst) = (f.pc, f.fp, f.inst);
		}
		f.inst != HOST_INST
	}

	// How many slots the args of a func of type t have
	#[cold]
	pub fn arg_slots(&self, t: u32) -> usize {
		width(&self.types.func(t).unwrap().params) as usize
	}

	// Collects what can't be reached. Wasm isn't running, but its state is saved
	pub fn collect(&mut self) {
		self.heap.begin();
		// the frame on top ends where its func says. When it's called the host, or is code of an init, all there is counts
		let mut top = self.stack.len();
		if self.inst != HOST_INST
			&& let Some((_, slots)) = self.scope(self.inst, self.pc)
		{
			top = top.min(self.fp as usize + slots as usize);
		}
		for i in 0..top {
			self.heap.maybe(self.stack[i]);
		}
		let traced = |t: ValType, r: &Registry| Storage::Val(t).traced(r);
		for g in &self.globals {
			if traced(g.ty.ty, &self.types) {
				self.heap.mark(self.gslots[g.slot as usize] as u32);
			}
		}
		for t in &self.tables {
			if traced(t.ty.elem, &self.types) {
				t.items.iter().for_each(|r| self.heap.mark(*r));
			}
		}
		for i in &self.insts {
			for (e, s) in i.elems.iter().zip(&i.m.elems) {
				if traced(s.ty, &i.m.types) {
					e.iter().for_each(|r| self.heap.mark(*r));
				}
			}
		}
		self.heap.finish(&self.types);
	}

	// Whether r is one of that type, given as heap_code has it for instance i. null isn't, unless it says so
	#[inline]
	pub fn is(&self, r: u32, null: bool, code: u32, i: &Inst) -> bool {
		if r == 0 {
			return null;
		}
		match crate::code::code_heap(code) {
			Heap::Type(t) => {
				let t = i.types[t as usize];
				let have = match self.types.comp(t) {
					Comp::Func(_) => self.funcs[r as usize - 1].ty,
					_ if r & 1 != 0 => return false,
					_ => self.heap.ty(r),
				};
				self.types.sub_type(have, t)
			}
			Heap::Any | Heap::Func | Heap::Extern | Heap::Exn => true,
			Heap::I31 => r & 1 != 0,
			Heap::Eq => r & 1 != 0 || self.heap.ty(r) != HOST,
			Heap::Struct => r & 1 == 0 && self.heap.ty(r) != HOST && matches!(self.types.comp(self.heap.ty(r)), Comp::Struct(_)),
			Heap::Array => r & 1 == 0 && matches!(self.types.comp(self.heap.ty(r)), Comp::Array(_)),
			_ => false,
		}
	}

	// Goes to what catches exception r. False when nothing here does, & the host has to
	pub fn unwind(&mut self, r: u32) -> bool {
		let obj = self.heap.ty(r);
		// SAFETY: an exception starts with its tag's number, right after the header
		let tag = unsafe { *(self.heap.at(r).add(8) as *const u32) };
		loop {
			let i = &self.insts[self.inst as usize];
			let (pc, top) = (self.pc & !TOP, self.pc & TOP);
			let ours = |c: &Catch| c.tag.is_none_or(|t| i.tags[t as usize] == tag);
			let found = match &i.m.native {
				Some(n) if top != 0 => n.catches(self.pc, ours),
				_ => i.m.handlers.iter().filter(|h| pc > h.from && pc <= h.to).find_map(|h| h.catches.iter().find(|c| ours(c))),
			};
			if let Some(c) = found {
				let mut to = self.fp as usize + c.slot as usize;
				if c.tag.is_some() {
					for &(at, log) in &self.types.types[obj as usize].at[1..] {
						// SAFETY: the exception has those fields, & the frame has room for what the label takes
						unsafe { get(self.heap.at(r).add(at as usize), log, self.stack.as_mut_ptr().add(to)) };
						to += if log == 4 { 2 } else { 1 };
					}
				}
				if c.exn {
					self.stack[to] = r as u64;
				}
				self.pc = c.target | top;
				return true;
			}
			let f = self.frames.pop().unwrap();
			if !self.goes(f) {
				return false;
			}
		}
	}

	// For tests: moves all that can move, & collects
	#[cfg(feature = "mix")]
	pub fn shake(&mut self) {
		fn moved<T: Copy>(v: &mut Vec<T>) {
			let mut w = Vec::with_capacity(v.len() + 1);
			w.extend_from_slice(v);
			unsafe { junk(v.as_mut_ptr(), v.len()) };
			*v = w;
		}
		self.collect();
		let n = self.heap.size();
		if n > 0 {
			self.heap.grow(n);
		}
		moved(&mut self.stack);
		moved(&mut self.frames);
		moved(&mut self.funcs);
		moved(&mut self.gslots);
		for i in 0..self.tables.len() {
			moved(&mut self.tables[i].items);
			self.table_moved(i);
		}
		for i in 0..self.mems.len() {
			let m = &mut self.mems[i];
			if (1..1 << 20).contains(&m.len) {
				m.room = m.len;
				let len = m.len;
				// a word more, so that it has to move
				m.grow(len + 8);
				m.len = len;
				self.mem_moved(i);
			}
		}
	}

	pub fn grow_table(&mut self, i: u32, n: u64, v: u32) -> Result<u64, Trap> {
		let t = &mut self.tables[i as usize];
		let have = t.items.len();
		if t.items.try_reserve_exact(n as usize).is_err() {
			return Ok(!0);
		}
		t.items.resize(have + n as usize, v);
		self.table_moved(i as usize);
		Ok(have as u64)
	}
}

// Copies a value of 1 << log bytes from the heap to a slot, & back
#[inline(always)]
pub unsafe fn get(p: *const u8, log: u32, to: *mut u64) {
	unsafe {
		match log {
			0 => *to = *p as u64,
			1 => *to = *(p as *const u16) as u64,
			2 => *to = *(p as *const u32) as u64,
			3 => *to = *(p as *const u64),
			_ => (to as *mut u128).write_unaligned((p as *const u128).read_unaligned()),
		}
	}
}
#[inline(always)]
pub unsafe fn put(p: *mut u8, log: u32, from: *const u64) {
	unsafe {
		match log {
			0 => *p = *from as u8,
			1 => *(p as *mut u16) = *from as u16,
			2 => *(p as *mut u32) = *from as u32,
			3 => *(p as *mut u64) = *from,
			_ => (p as *mut u128).write_unaligned((from as *const u128).read_unaligned()),
		}
	}
}
