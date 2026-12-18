// Loads a static Linux program (waxhost) & jumps to it in ring 0.
// A static PIE goes anywhere: musl's start code applies its own relocations.
// The stack is set up like Linux's: argc, argv, envp, then the aux vector
use crate::mem;
use alloc::vec::Vec;

const PT_LOAD: u32 = 1;
const PT_PHDR: u32 = 6;
const STACK: usize = 64 << 20;

fn u16at(b: &[u8], at: usize) -> usize {
	u16::from_le_bytes(b[at..at + 2].try_into().unwrap()) as usize
}
fn u32at(b: &[u8], at: usize) -> u32 {
	u32::from_le_bytes(b[at..at + 4].try_into().unwrap())
}
fn u64at(b: &[u8], at: usize) -> usize {
	u64::from_le_bytes(b[at..at + 8].try_into().unwrap()) as usize
}

// img is in pages from mem::alloc, which are freed once it's loaded
pub fn run(img: &'static [u8], argv: &[&str], envp: &[&str]) -> Result<core::convert::Infallible, &'static str> {
	if img.len() < 64 || &img[..4] != b"\x7fELF" || img[4] != 2 || u16at(img, 18) != 62 {
		return Err("not an x86_64 ELF file");
	}
	let ety = u16at(img, 16);
	let (entry, phoff, phent, phnum) = (u64at(img, 24), u64at(img, 32), u16at(img, 54), u16at(img, 56));
	let ph = |i: usize| &img[phoff + i * phent..phoff + (i + 1) * phent];
	let (mut lo, mut hi) = (usize::MAX, 0);
	for i in 0..phnum {
		let p = ph(i);
		if u32at(p, 0) == PT_LOAD {
			lo = lo.min(u64at(p, 16) & !(mem::PAGE - 1));
			hi = hi.max(u64at(p, 16) + u64at(p, 40));
		}
	}
	if hi == 0 {
		return Err("no segments to load");
	}
	// a PIE (ET_DYN) goes where there's room, a fixed one where it says
	let base = if ety == 3 {
		mem::alloc(hi - lo).ok_or("no memory for the program")? - lo
	} else {
		mem::reserve(lo, hi);
		unsafe { core::ptr::write_bytes(lo as *mut u8, 0, hi - lo) };
		0
	};
	if crate::sys::strace() {
		crate::kprintln!("[program loaded at {base:#x}]");
	}
	let mut phdr = 0;
	for i in 0..phnum {
		let p = ph(i);
		let (off, va, filesz) = (u64at(p, 8), u64at(p, 16), u64at(p, 32));
		match u32at(p, 0) {
			PT_LOAD => {
				unsafe { core::ptr::copy_nonoverlapping(img[off..].as_ptr(), (base + va) as *mut u8, filesz) };
				if off <= phoff && phoff < off + filesz {
					phdr = base + va + phoff - off;
				}
			}
			PT_PHDR => phdr = base + va,
			_ => {}
		}
	}
	mem::free(img.as_ptr() as usize, img.as_ptr() as usize + img.len());

	let stack = mem::alloc(STACK).ok_or("no memory for the stack")?;
	let mut sp = stack + STACK;
	// the strings & 16 random bytes go at the top
	let mut push = |b: &[u8]| {
		sp -= b.len();
		unsafe { core::ptr::copy_nonoverlapping(b.as_ptr(), sp as *mut u8, b.len()) };
		sp
	};
	let mut strs = |l: &[&str]| -> Vec<usize> {
		l.iter()
			.map(|s| {
				push(&[0]);
				push(s.as_bytes())
			})
			.collect()
	};
	let args = strs(argv);
	let envs = strs(envp);
	let random = push(&crate::time::rdtsc().to_le_bytes().repeat(2));
	let aux = [
		(3, phdr),      // AT_PHDR
		(4, phent),     // AT_PHENT
		(5, phnum),     // AT_PHNUM
		(6, mem::PAGE), // AT_PAGESZ
		(7, 0),         // AT_BASE: no interpreter
		(9, base + entry), // AT_ENTRY
		(11, 0),        // AT_UID
		(12, 0),
		(13, 0),
		(14, 0),
		(23, 0),        // AT_SECURE
		(25, random),   // AT_RANDOM
		(0, 0),
	];
	let mut words: Vec<usize> = Vec::new();
	words.push(args.len());
	words.extend(&args);
	words.push(0);
	words.extend(&envs);
	words.push(0);
	for (k, v) in aux {
		words.push(k);
		words.push(v);
	}
	sp = (sp - words.len() * 8) & !15;
	unsafe {
		core::ptr::copy_nonoverlapping(words.as_ptr(), sp as *mut usize, words.len());
		crate::sys::wrmsr(0xc000_0100, 0);
		core::arch::asm!(
			"mov rsp, {sp}",
			"xor ebp, ebp",
			"xor edx, edx",
			// the program runs with interrupts on, for the timer
			"sti",
			"jmp {entry}",
			sp = in(reg) sp,
			entry = in(reg) base + entry,
			options(noreturn)
		)
	}
}
