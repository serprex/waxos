// The heap for GC objects: mark & sweep, nothing moves. It's one run of memory in blocks of 32 KiB. A block has cells of
// one size, or is part of one large object.
// A ref is 32 bits: 0 is null, odd ones are i31, & the rest are an object's offset / 4. So the heap can be copied or
// moved as a whole. An object starts with its type, u32, & an array's length, u32. Type 0 is a free cell
use crate::types::{Comp, Registry};
use alloc::alloc::{Layout, alloc_zeroed, dealloc};
use alloc::vec::Vec;

pub const BLOCK: usize = 32 << 10;
// 8 byte words in a block, each with a mark bit
const WORDS: usize = BLOCK / 8;
const BITS: usize = WORDS / 64;
// how many blocks can be in use before the first collection
const FIRST: usize = 256;
// refs are 32 bits
const MOST: usize = (1 << 34) / BLOCK;

// cell sizes in words. Larger objects have blocks of their own. jit/x86-gc.wa has the first of these too
const CELLS: [u16; 32] =
	[1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 256, 320, 409, 512, 682, 1024];
const SMALL: usize = 1024;
const CLASS: [u8; SMALL + 1] = {
	let mut t = [0; SMALL + 1];
	let (mut i, mut c) = (0, 0);
	while i <= SMALL {
		if i > CELLS[c] as usize {
			c += 1;
		}
		t[i] = c as u8;
		i += 1;
	}
	t
};

#[derive(Clone, Copy, PartialEq)]
enum Block {
	Free,
	// cells of this class
	Cells(u8),
	// the first of this many blocks
	Large(u32),
	// the rest of them
	Rest,
}

pub struct GcHeap {
	base: *mut u8,
	blocks: Vec<Block>,
	marks: Vec<u64>,
	// each class's free cells: the first one's ref, which has the next where an array has its length
	free: [u32; CELLS.len()],
	// blocks with dead cells that aren't free cells yet
	unswept: [Vec<u32>; CELLS.len()],
	used: usize,
	// collect when this many are used
	limit: usize,
	// no block before this is free
	hint: usize,
	todo: Vec<u32>,
}

// SAFETY: base is only its own
unsafe impl Send for GcHeap {}

impl Drop for GcHeap {
	fn drop(&mut self) {
		if !self.base.is_null() {
			unsafe { dealloc(self.base, Self::room(self.blocks.len())) };
		}
	}
}

impl GcHeap {
	pub fn new() -> GcHeap {
		GcHeap {
			base: core::ptr::null_mut(),
			blocks: Vec::new(),
			marks: Vec::new(),
			free: [0; CELLS.len()],
			unswept: [const { Vec::new() }; CELLS.len()],
			used: 0,
			limit: FIRST,
			hint: 1,
			todo: Vec::new(),
		}
	}

	fn room(blocks: usize) -> Layout {
		Layout::from_size_align(blocks * BLOCK, 16).unwrap()
	}

	// For compiled code, which takes the first of a class itself, as alloc does
	pub fn free_cells(&mut self) -> *mut u32 {
		self.free.as_mut_ptr()
	}

	pub fn size(&self) -> usize {
		self.blocks.len() * BLOCK
	}

	#[inline(always)]
	pub fn at(&self, r: u32) -> *mut u8 {
		// SAFETY: r is a ref to an object in the heap
		unsafe { self.base.add(r as usize * 4) }
	}
	#[inline(always)]
	pub fn ty(&self, r: u32) -> u32 {
		unsafe { *(self.at(r) as *const u32) }
	}
	#[inline(always)]
	pub fn len(&self, r: u32) -> u32 {
		unsafe { *(self.at(r) as *const u32).add(1) }
	}
	#[inline(always)]
	fn head(&self, r: u32, ty: u32, len: u32) {
		unsafe { *(self.at(r) as *mut u64) = ty as u64 | (len as u64) << 32 }
	}

	// Room for an object of that many bytes, its header too. What's after the header isn't cleared.
	// None when it takes a call of more() first
	#[inline(always)]
	pub fn alloc(&mut self, bytes: usize, ty: u32, len: u32) -> Option<u32> {
		let words = bytes.div_ceil(8);
		if words <= SMALL {
			let c = CLASS[words] as usize;
			let r = self.free[c];
			if r != 0 {
				self.free[c] = self.len(r);
				self.head(r, ty, len);
				return Some(r);
			}
		}
		self.slow(words, ty, len)
	}

	#[cold]
	fn slow(&mut self, words: usize, ty: u32, len: u32) -> Option<u32> {
		if words > SMALL {
			let n = words.div_ceil(WORDS);
			if self.used + n > self.limit {
				return None;
			}
			let b = self.find(n)?;
			self.blocks[b] = Block::Large(n as u32);
			self.blocks[b + 1..b + n].fill(Block::Rest);
			self.used += n;
			let r = (b * BLOCK / 4) as u32;
			self.head(r, ty, len);
			return Some(r);
		}
		let c = CLASS[words] as usize;
		while self.free[c] == 0 {
			if let Some(b) = self.unswept[c].pop() {
				self.sweep(b as usize, c);
				continue;
			}
			if self.used >= self.limit {
				return None;
			}
			let b = self.find(1)?;
			self.blocks[b] = Block::Cells(c as u8);
			self.used += 1;
			self.marks[b * BITS..(b + 1) * BITS].fill(0);
			self.sweep(b, c);
		}
		self.alloc(words * 8, ty, len)
	}

	// The first of n free blocks in a row. Block 0 is never used, as null is 0
	fn find(&mut self, n: usize) -> Option<usize> {
		while self.hint < self.blocks.len() && self.blocks[self.hint] != Block::Free {
			self.hint += 1;
		}
		let mut run = 0;
		for i in self.hint..self.blocks.len() {
			run = if self.blocks[i] == Block::Free { run + 1 } else { 0 };
			if run == n {
				return Some(i + 1 - n);
			}
		}
		None
	}

	fn marked(&self, word: usize) -> bool {
		self.marks[word / 64] >> (word % 64) & 1 != 0
	}

	// Makes free cells of those in block b that aren't marked
	fn sweep(&mut self, b: usize, c: usize) {
		let size = CELLS[c] as usize;
		let mut next = self.free[c];
		for i in (0..WORDS / size).rev() {
			let w = b * WORDS + i * size;
			if !self.marked(w) {
				let r = (w * 2) as u32;
				self.head(r, 0, next);
				next = r;
			}
		}
		self.free[c] = next;
	}

	// Whether there's been enough new since the last collection that it's worth one
	pub fn full(&self, bytes: usize) -> bool {
		self.used + bytes.div_ceil(BLOCK) > self.limit
	}

	// First step of a collection: after this, mark each root
	pub fn begin(&mut self) {
		// a slot on the stack may still have a ref to a dead object, whose own refs mean nothing now. So none can be left
		for c in 0..CELLS.len() {
			while let Some(b) = self.unswept[c].pop() {
				self.sweep(b as usize, c);
			}
		}
		self.marks.fill(0);
	}

	// Marks r, when it's a ref to an object
	pub fn mark(&mut self, r: u32) {
		if r == 0 || r & 1 != 0 {
			return;
		}
		let w = r as usize / 2;
		let bit = 1 << (w % 64);
		if self.marks[w / 64] & bit == 0 {
			self.marks[w / 64] |= bit;
			self.todo.push(r);
		}
	}

	// The same for a slot of the stack, which can hold anything
	pub fn maybe(&mut self, v: u64) {
		if v == 0 || v & 1 != 0 || v >> 32 != 0 {
			return;
		}
		let w = v as usize / 2;
		let ok = match self.blocks.get(w / WORDS) {
			Some(Block::Cells(c)) => {
				let size = CELLS[*c as usize] as usize;
				let i = w % WORDS;
				i.is_multiple_of(size) && i / size < WORDS / size && self.ty(v as u32) != 0
			}
			Some(Block::Large(_)) => w.is_multiple_of(WORDS),
			_ => false,
		};
		if ok {
			self.mark(v as u32);
		}
	}

	// Marks all that's reached from what's marked, then frees the rest
	pub fn finish(&mut self, types: &Registry) {
		while let Some(r) = self.todo.pop() {
			let t = &types.types[self.ty(r) as usize];
			let p = self.at(r);
			// SAFETY: the object is as its type says
			unsafe {
				if let Comp::Array(_) = t.sub.comp {
					if t.traced {
						for i in 0..self.len(r) as usize {
							self.mark(*(p.add(8) as *const u32).add(i));
						}
					}
				} else {
					for &o in &t.refs {
						self.mark(*(p.add(o as usize) as *const u32));
					}
				}
			}
		}
		self.free = [0; CELLS.len()];
		let mut b = 1;
		while b < self.blocks.len() {
			let m = b * BITS..(b + 1) * BITS;
			let mut n = 1;
			match self.blocks[b] {
				Block::Cells(c) => {
					if self.marks[m].iter().all(|m| *m == 0) {
						self.blocks[b] = Block::Free;
						self.used -= 1;
					} else {
						self.unswept[c as usize].push(b as u32);
					}
				}
				Block::Large(l) => {
					n = l as usize;
					if self.marks[m.start] & 1 == 0 {
						self.blocks[b..b + n].fill(Block::Free);
						self.used -= n;
					}
				}
				_ => {}
			}
			b += n;
		}
		self.hint = 1;
		self.limit = (self.used * 2).max(FIRST);
	}

	// How large the heap has to be so that alloc has room for that many bytes, if it's not so already: at least, & at most
	pub fn need(&mut self, bytes: usize) -> Option<(usize, usize)> {
		let n = if bytes.div_ceil(8) > SMALL { bytes.div_ceil(BLOCK) } else { 1 };
		self.limit = self.limit.max(self.used + n);
		if self.find(n).is_some() {
			return None;
		}
		let now = self.blocks.len();
		Some(((now + n + 8) * BLOCK, (self.limit.max(now) + n + 8) * BLOCK))
	}

	// Makes it that many bytes. False when there's no memory for it
	pub fn grow(&mut self, bytes: usize) -> bool {
		let n = bytes / BLOCK;
		if n > MOST || self.marks.try_reserve(n * BITS - self.marks.len()).is_err() || self.blocks.try_reserve(n - self.blocks.len()).is_err() {
			return false;
		}
		// SAFETY: n is more than there were, & base has as many as blocks says
		unsafe {
			let p = alloc_zeroed(Self::room(n));
			if p.is_null() {
				return false;
			}
			if !self.base.is_null() {
				core::ptr::copy_nonoverlapping(self.base, p, self.size());
				crate::core::junk(self.base, self.size());
				dealloc(self.base, Self::room(self.blocks.len()));
			}
			self.base = p;
		}
		self.blocks.resize(n, Block::Free);
		self.blocks[0] = Block::Rest;
		self.marks.resize(n * BITS, 0);
		true
	}
}
