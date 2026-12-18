// What a file holds: pages from mem.rs, found through a table of two levels.
// A part never written is a hole: it has no page & reads as zeros
use crate::fs::{EFBIG, ENOSPC};
use crate::mem::{self, PAGE};
use alloc::vec::Vec;

// page numbers in one table page
const FAN: usize = PAGE / 4;
// the largest a file can be: what a full top level covers
const MAX: usize = FAN * FAN * PAGE;

#[derive(Default)]
pub struct Data {
	len: usize,
	// each is a page of FAN page numbers. 0 is none, at both levels
	top: Vec<u32>,
	// how many pages hold data
	held: usize,
}

// The page numbers in table page t
fn table(t: u32) -> &'static mut [u32; FAN] {
	// SAFETY: t is a page only this file has, & the borrow ends before another is made
	unsafe { &mut *((t as usize * PAGE) as *mut [u32; FAN]) }
}

fn page(p: u32) -> &'static mut [u8; PAGE] {
	// SAFETY: as table
	unsafe { &mut *((p as usize * PAGE) as *mut [u8; PAGE]) }
}

impl Data {
	pub fn len(&self) -> usize {
		self.len
	}

	pub fn pages(&self) -> usize {
		self.held
	}

	// The number of the file's page i, 0 for a hole
	fn at(&self, i: usize) -> u32 {
		match self.top.get(i / FAN) {
			None | Some(0) => 0,
			Some(&t) => table(t)[i % FAN],
		}
	}

	// The same, but a hole gets a page. None when there's no memory for it
	fn fill(&mut self, i: usize) -> Option<u32> {
		let k = i / FAN;
		if k >= self.top.len() {
			if mem::heap_tight() {
				return None;
			}
			self.top.try_reserve_exact(k + 1 - self.top.len()).ok()?;
			self.top.resize(k + 1, 0);
		}
		if self.top[k] == 0 {
			self.top[k] = mem::file_page()?;
		}
		let e = &mut table(self.top[k])[i % FAN];
		if *e == 0 {
			*e = mem::file_page()?;
			self.held += 1;
		}
		Some(*e)
	}

	// Copies what's at `at` to b, giving how much there was
	pub fn read(&self, at: usize, b: &mut [u8]) -> usize {
		let n = b.len().min(self.len.saturating_sub(at));
		let mut done = 0;
		while done < n {
			let (i, off) = ((at + done) / PAGE, (at + done) % PAGE);
			let k = (PAGE - off).min(n - done);
			let to = &mut b[done..done + k];
			match self.at(i) {
				0 => to.fill(0),
				p => to.copy_from_slice(&page(p)[off..off + k]),
			}
			done += k;
		}
		n
	}

	// Puts b at `at`, giving how much went in: less than all when memory runs out
	pub fn write(&mut self, at: usize, b: &[u8]) -> Result<usize, isize> {
		if b.is_empty() {
			return Ok(0);
		}
		if at >= MAX {
			return Err(EFBIG);
		}
		let n = b.len().min(MAX - at);
		let mut done = 0;
		while done < n {
			let (i, off) = ((at + done) / PAGE, (at + done) % PAGE);
			let k = (PAGE - off).min(n - done);
			let Some(p) = self.fill(i) else { break };
			page(p)[off..off + k].copy_from_slice(&b[done..done + k]);
			done += k;
		}
		if done == 0 {
			return Err(ENOSPC);
		}
		self.len = self.len.max(at + done);
		Ok(done)
	}

	// Cuts the file to len, or makes it longer with a hole
	pub fn resize(&mut self, len: usize) -> Result<(), isize> {
		if len > MAX {
			return Err(EFBIG);
		}
		if len < self.len {
			// zeros past the end, in case it gets longer again
			if len % PAGE != 0 {
				if let p @ 1.. = self.at(len / PAGE) {
					page(p)[len % PAGE..].fill(0);
				}
			}
			let keep = len.div_ceil(PAGE);
			for k in keep / FAN..self.top.len() {
				let t = self.top[k];
				if t == 0 {
					continue;
				}
				let from = keep.saturating_sub(k * FAN);
				for e in &mut table(t)[from..] {
					if *e != 0 {
						mem::free_file_page(*e);
						*e = 0;
						self.held -= 1;
					}
				}
				if from == 0 {
					mem::free_file_page(t);
					self.top[k] = 0;
				}
			}
			self.top.truncate(keep.div_ceil(FAN));
		}
		self.len = len;
		Ok(())
	}
}

impl Drop for Data {
	fn drop(&mut self) {
		// a write that ran out of memory can leave a table past the end, so len isn't enough to go by
		self.len = usize::MAX;
		let _ = self.resize(0);
	}
}
