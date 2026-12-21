// Loads flat waxhost image: copied to LOAD, entry at offset 0.
//
// Waxhost is linked as a non-PIE static musl executable at a fixed address
// (host/flat.ld). Its crt (host/crt.S) puts an auxv after envp naming the
// PT_TLS header linker script wrote, so musl's init_tls sets up TLS.
// Stack is like Linux: argc, argv, envp, then room for auxv, then the strings.
use crate::mem;
use alloc::vec::Vec;

const STACK: usize = 64 << 20;
// where host/flat.ld links the image
const LOAD: usize = 0x1000_0000;
// auxv room: host/crt.S writes AT_PHDR/PHENT/PHNUM/PAGESZ/AT_NULL there
const AUXV: usize = 16;

// img is in pages from mem::alloc, which are freed once it's loaded
pub fn run(img: &'static [u8], argv: &[&str], envp: &[&str]) -> Result<core::convert::Infallible, &'static str> {
	let (at, len) = (LOAD, img.len());
	let pages = mem::round(len);
	if at + pages > mem::MAPPED {
		return Err("image outside memory");
	}
	mem::reserve(at, at + pages);
	unsafe {
		core::ptr::copy_nonoverlapping(img.as_ptr(), at as *mut u8, len);
		core::ptr::write_bytes((at + len) as *mut u8, 0, pages - len);
	}
	mem::free(img.as_ptr() as usize, img.as_ptr() as usize + img.len());
	if crate::sys::strace() {
		crate::kprintln!("[program loaded at {at:#x}, {len} bytes]");
	}

	let stack = mem::alloc(STACK).ok_or("no memory for the stack")?;
	let mut sp = stack + STACK;
	// the strings go at the top; argv & envp then are pointers into them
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
	let mut words: Vec<usize> = Vec::new();
	words.push(args.len());
	words.extend(&args);
	words.push(0);
	words.extend(&envs);
	words.push(0);
	// room for an auxv: host/crt.S fills it with the program headers musl's
	// init_tls reads (see host/crt.S); the kernel writes no auxv itself
	words.resize(words.len() + AUXV, 0);
	// SysV: sp is 16-aligned before _start pushes, so a call sees rsp % 16 == 8
	sp = (sp - words.len() * 8) & !15;
	unsafe {
		core::ptr::copy_nonoverlapping(words.as_ptr(), sp as *mut usize, words.len());
		crate::sys::wrmsr(0xc000_0100, 0);
		core::arch::asm!(
			"mov rsp, {sp}",
			"xor ebp, ebp",
			"xor edx, edx",
			// interrupts come on for the timer, as the program runs in ring 0
			"sti",
			"jmp {entry}",
			sp = in(reg) sp,
			entry = in(reg) at,
			options(noreturn)
		)
	}
}
