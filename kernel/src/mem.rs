// Physical memory, which is also virtual as the first 4 GiB are mapped 1:1.
// A bitmap says which pages are free. Runs of pages are looked for from the bottom, for mmap & the
// kernel heap; the single pages files are kept in come from the top, so they don't break up the rest
use crate::kprintln;
use linked_list_allocator::LockedHeap;

pub const PAGE: usize = 4096;
// what the boot page tables map
pub const MAPPED: usize = 4 << 30;
const WORDS: usize = MAPPED / PAGE / 64;
// pages files leave free, so programs still run when /tmp is full
const RESERVE: usize = (128 << 20) / PAGE;
// when the kernel heap has less than this, no more files are made
const HEAP_SPARE: usize = 8 << 20;

#[global_allocator]
static HEAP: LockedHeap = LockedHeap::empty();

struct Map {
	// a bit for each page, 1 when it's free
	bits: [u64; WORDS],
	// how many are free
	n: usize,
	// no word below low or above high has a free page
	low: usize,
	high: usize,
	// how many pages files hold
	files: usize,
}

static mut MAP: Map = Map { bits: [0; WORDS], n: 0, low: 0, high: 0, files: 0 };

#[allow(static_mut_refs)]
fn map() -> &'static mut Map {
	// SAFETY: only core 0 comes here, with interrupts off, so nothing else holds it
	unsafe { &mut MAP }
}

pub fn round(n: usize) -> usize {
	n.div_ceil(PAGE) * PAGE
}

// The words that pages [a, b) are in, each with a mask of its bits for them
fn words(mut a: usize, b: usize) -> impl Iterator<Item = (usize, u64)> {
	core::iter::from_fn(move || {
		if a >= b {
			return None;
		}
		let (w, at) = (a / 64, a % 64);
		let n = (64 - at).min(b - a);
		a += n;
		Some((w, u64::MAX >> (64 - n) << at))
	})
}

// The pages [start, end) touches
fn pages(start: usize, end: usize) -> (usize, usize) {
	(start / PAGE, end.min(MAPPED).div_ceil(PAGE))
}

// Adds [start, end) to the free memory
pub fn free(start: usize, end: usize) {
	let m = map();
	let (a, b) = pages(start, end);
	let mut twice = 0;
	for (w, mask) in words(a, b) {
		twice += (m.bits[w] & mask).count_ones();
		m.n += (mask & !m.bits[w]).count_ones() as usize;
		m.bits[w] |= mask;
		m.low = m.low.min(w);
		m.high = m.high.max(w);
	}
	if twice > 0 {
		kprintln!("[waxos: {twice} pages of {start:#x}-{end:#x} were free already]");
	}
}

// Takes [start, end) out of the free memory, for memory that's in use from the start
pub fn reserve(start: usize, end: usize) {
	let m = map();
	let (a, b) = pages(start, end);
	for (w, mask) in words(a, b) {
		m.n -= (m.bits[w] & mask).count_ones() as usize;
		m.bits[w] &= !mask;
	}
}

// The first of n free pages in a row
fn find(n: usize) -> Option<usize> {
	let m = map();
	while m.low < WORDS - 1 && m.bits[m.low] == 0 {
		m.low += 1;
	}
	let mut run = 0;
	for i in m.low..=m.high {
		match m.bits[i] {
			0 => run = 0,
			u64::MAX => {
				run += 64;
				if run >= n {
					return Some((i + 1) * 64 - run);
				}
			}
			w => {
				for b in 0..64 {
					run = if w >> b & 1 == 1 { run + 1 } else { 0 };
					if run == n {
						return Some(i * 64 + b + 1 - n);
					}
				}
			}
		}
	}
	None
}

// n bytes of zeroed memory, page aligned, or None
pub fn alloc(n: usize) -> Option<usize> {
	let at = take(n)?;
	// SAFETY: the range was free & is mapped
	unsafe { core::ptr::write_bytes(at as *mut u8, 0, round(n.max(1))) };
	Some(at)
}

// The same, but with whatever was in it
pub fn take(n: usize) -> Option<usize> {
	if n > MAPPED {
		return None;
	}
	let n = round(n.max(1));
	let at = find(n / PAGE)? * PAGE;
	reserve(at, at + n);
	Some(at)
}

// A zeroed page for a file, by number. None when only the reserve is left
pub fn file_page() -> Option<u32> {
	let m = map();
	if m.n <= RESERVE {
		return None;
	}
	while m.bits[m.high] == 0 {
		m.high -= 1;
	}
	let b = 63 - m.bits[m.high].leading_zeros() as usize;
	m.bits[m.high] &= !(1 << b);
	m.n -= 1;
	m.files += 1;
	let p = m.high * 64 + b;
	// SAFETY: the page was free & is mapped
	unsafe { core::ptr::write_bytes((p * PAGE) as *mut u8, 0, PAGE) };
	Some(p as u32)
}

pub fn free_file_page(p: u32) {
	let at = p as usize * PAGE;
	free(at, at + PAGE);
	map().files -= 1;
}

// How many pages files hold, & how many more they can have
pub fn file_pages() -> (usize, usize) {
	let m = map();
	(m.files, m.n.saturating_sub(RESERVE))
}

pub fn free_bytes() -> usize {
	map().n * PAGE
}

pub fn init_heap(size: usize) {
	let at = alloc(size).expect("no memory for the kernel heap");
	// SAFETY: the memory was just taken for the heap alone
	unsafe { HEAP.lock().init(at as *mut u8, size) };
}

// Whether the kernel heap is nearly full
pub fn heap_tight() -> bool {
	HEAP.lock().free() < HEAP_SPARE
}
