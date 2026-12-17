// Physical memory, which is also virtual as the first 4 GiB are mapped 1:1.
// Free memory is a sorted list of page ranges; allocations take the first that fits.
// mmap gets its memory here, & so does the kernel heap
use linked_list_allocator::LockedHeap;

pub const PAGE: usize = 4096;
// what the boot page tables map
pub const MAPPED: usize = 4 << 30;
const MAXRANGES: usize = 4096;

#[global_allocator]
static HEAP: LockedHeap = LockedHeap::empty();

struct Free {
	// [start, end) pairs, sorted & not touching
	r: [(usize, usize); MAXRANGES],
	n: usize,
}

static mut FREE: Free = Free { r: [(0, 0); MAXRANGES], n: 0 };

#[allow(static_mut_refs)]
fn free_list() -> &'static mut Free {
	// SAFETY: one CPU & no interrupts, so nothing else holds it
	unsafe { &mut FREE }
}

pub fn round(n: usize) -> usize {
	n.div_ceil(PAGE) * PAGE
}

// Adds [start, end) to the free memory
pub fn free(start: usize, end: usize) {
	let f = free_list();
	let (start, end) = (start & !(PAGE - 1), round(end));
	if start >= end {
		return;
	}
	let i = f.r[..f.n].partition_point(|r| r.0 < start);
	let joinl = i > 0 && f.r[i - 1].1 == start;
	let joinr = i < f.n && f.r[i].0 == end;
	match (joinl, joinr) {
		(true, true) => {
			f.r[i - 1].1 = f.r[i].1;
			f.r.copy_within(i + 1..f.n, i);
			f.n -= 1;
		}
		(true, false) => f.r[i - 1].1 = end,
		(false, true) => f.r[i].0 = start,
		(false, false) => {
			assert!(f.n < MAXRANGES, "free memory is too broken up");
			f.r.copy_within(i..f.n, i + 1);
			f.r[i] = (start, end);
			f.n += 1;
		}
	}
}

// Takes [start, end) out of the free memory, for memory that's in use from the start
pub fn reserve(start: usize, end: usize) {
	let f = free_list();
	let (start, end) = (start & !(PAGE - 1), round(end));
	let mut i = 0;
	while i < f.n {
		let (a, b) = f.r[i];
		if b <= start || a >= end {
			i += 1;
			continue;
		}
		// remove the range, putting back the parts outside [start, end)
		f.r.copy_within(i + 1..f.n, i);
		f.n -= 1;
		if a < start {
			free(a, start);
		}
		if b > end {
			free(end, b);
		}
	}
}

// n bytes of zeroed memory, page aligned, or None
pub fn alloc(n: usize) -> Option<usize> {
	let f = free_list();
	let n = round(n.max(1));
	let i = f.r[..f.n].iter().position(|r| r.1 - r.0 >= n)?;
	let at = f.r[i].0;
	f.r[i].0 += n;
	if f.r[i].0 == f.r[i].1 {
		f.r.copy_within(i + 1..f.n, i);
		f.n -= 1;
	}
	// SAFETY: the range was free & is mapped
	unsafe { core::ptr::write_bytes(at as *mut u8, 0, n) };
	Some(at)
}

pub fn free_bytes() -> usize {
	let f = free_list();
	f.r[..f.n].iter().map(|r| r.1 - r.0).sum()
}

pub fn init_heap(size: usize) {
	let at = alloc(size).expect("no memory for the kernel heap");
	// SAFETY: the memory was just taken for the heap alone
	unsafe { HEAP.lock().init(at as *mut u8, size) };
}
