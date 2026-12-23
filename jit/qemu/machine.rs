// Another kind of CPU to run compiled code on: QEMU, with all its memory shared with us at the same addresses.
// Only compiled code runs there, so everything else is as fast as without it. What's at BOX says what it should do, see arm.s & riscv.s
use std::alloc::{GlobalAlloc, Layout, System};
use std::os::unix::process::CommandExt;
use std::process::{Child, Command};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering::*};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const SIZE: usize = 64 << 30;
const BOX: usize = 0x300000;
// what's before this has the above, & what QEMU tells of its devices
const HEAP: usize = 1 << 30;
// how long one call can take
const LIMIT: Duration = Duration::from_secs(120);

unsafe extern "C" {
	fn memfd_create(name: *const i8, flags: u32) -> i32;
	fn ftruncate(fd: i32, n: i64) -> i32;
	fn mmap(a: *mut u8, n: usize, prot: i32, flags: i32, fd: i32, off: i64) -> *mut u8;
	fn madvise(a: *mut u8, n: usize, what: i32) -> i32;
	fn prctl(what: i32, a: u64, b: u64, c: u64, d: u64) -> i32;
}

pub struct Machine {
	base: usize,
	child: Mutex<Child>,
}
static MACHINE: OnceLock<Machine> = OnceLock::new();

pub fn get() -> Option<&'static Machine> {
	MACHINE.get()
}

// From here on, all that's allocated is where the machine sees it too
pub fn start(cpu: &str) {
	// riscv has only what the backend asks for, & loads that need not be aligned
	let (base, qemu, args, code): (usize, _, &[&str], &[u8]) = match cpu {
		"arm" => (1 << 30, "qemu-system-aarch64", &["-cpu", "cortex-a72", "-device", "loader,addr=0x40200000,cpu-num=0"], include_bytes!("arm.bin")),
		"riscv" => (1 << 31, "qemu-system-riscv64", &["-cpu", "rv64,c=off,v=off,zba=off,zbb=off,zbc=off,zbs=off,zfa=off,zicond=off", "-bios", "none"], include_bytes!("riscv.bin")),
		_ => panic!("no such cpu: {cpu}"),
	};
	unsafe {
		let fd = memfd_create(c"jit".as_ptr(), 0);
		assert!(fd >= 0 && ftruncate(fd, SIZE as i64) == 0);
		// shared, & only when nothing is there
		let at = mmap(base as *mut u8, SIZE, 3, 0x100001, fd, 0);
		assert!(at as usize == base, "no room at {base:x}");
		// too large for a core dump
		madvise(at, SIZE, 16);
		let put = |at: usize, b: &[u8]| std::ptr::copy_nonoverlapping(b.as_ptr(), (base + at) as *mut u8, b.len());
		if cpu == "arm" {
			let from = 0x200000;
			put(from, code);
			for i in 0..512u64 {
				put(0x301000 + i as usize * 8, &(i << 30 | 0x701).to_le_bytes());
			}
			let fault = u64::from_le_bytes(code[code.len() - 8..].try_into().unwrap()) as usize;
			for i in 0..16 {
				let v = 0x302000 + i * 0x80;
				put(v, &(0x14000000 | (from + fault).wrapping_sub(v) as u32 >> 2 & 0x3ffffff).to_le_bytes());
			}
		} else {
			put(0, code);
		}
		put(BOX, &9u64.to_le_bytes());
		let mut c = Command::new(qemu);
		c.args(["-M", "virt,memory-backend=ram", "-m", "64G", "-display", "none", "-monitor", "none", "-serial", "none", "-nodefaults"]);
		c.arg("-object").arg(format!("memory-backend-file,id=ram,size=64G,share=on,mem-path=/proc/self/fd/{fd}")).args(args);
		// it ends when we do, however that is
		c.pre_exec(|| {
			prctl(1, 9, 0, 0, 0);
			Ok(())
		});
		let child = Mutex::new(c.spawn().unwrap_or_else(|e| panic!("{qemu}: {e}")));
		let m = Machine { base, child };
		m.wait();
		MACHINE.set(m).ok().unwrap();
	}
	NEXT.store(base + HEAP, SeqCst);
	END.store(base + SIZE, SeqCst);
}

impl Machine {
	fn part(&self, i: usize) -> &AtomicU64 {
		unsafe { &*((self.base + BOX + i * 8) as *const AtomicU64) }
	}
	// till it's done
	fn wait(&self) {
		let from = Instant::now();
		for i in 1u64.. {
			match self.part(0).load(Acquire) {
				0 => return,
				3 => {
					let [cause, at, a] = [5, 6, 7].map(|i| self.part(i).load(Relaxed) as usize);
					let seen = at % 4 == 0 && (self.base..self.base + SIZE - 32).contains(&at.wrapping_sub(16));
					let code = if seen { unsafe { std::slice::from_raw_parts((at - 16) as *const u32, 8) } } else { &[] };
					panic!("a fault in compiled code: cause {cause:x}, at {at:x}, for address {a:x}. Code from 16 before it: {code:08x?}");
				}
				_ => std::hint::spin_loop(),
			}
			if i % 100000 == 0 {
				assert!(self.child.lock().unwrap().try_wait().unwrap().is_none(), "QEMU ended");
				assert!(from.elapsed() < LIMIT, "compiled code takes too long");
			}
		}
	}
	fn ask(&self, what: u64, args: [u64; 3]) -> u64 {
		for (i, a) in args.iter().enumerate() {
			self.part(i + 1).store(*a, Relaxed);
		}
		self.part(0).store(what, Release);
		self.wait();
		self.part(4).load(Relaxed)
	}
	pub fn call(&self, f: *const u8, x: *mut u8) -> u32 {
		self.ask(1, [f as u64, x as u64, 0]) as u32
	}
	// The machine copies it itself, as it has to know that there's new code. Up to 15 bytes more are copied
	pub fn code(&self, from: *const u8, to: *mut u8, n: usize) {
		self.ask(2, [to as u64, from as u64, n.next_multiple_of(16) as u64]);
	}
}

// Every size is a power of 2, with a list of free ones for each

pub struct Shared;
static NEXT: AtomicUsize = AtomicUsize::new(0);
static END: AtomicUsize = AtomicUsize::new(0);
static LOCK: AtomicBool = AtomicBool::new(false);
static FREE: [AtomicUsize; 40] = [const { AtomicUsize::new(0) }; 40];
const BIG: usize = 1 << 20;

fn size(l: Layout) -> usize {
	l.size().max(l.align()).max(16).next_power_of_two()
}
fn locked<T>(f: impl FnOnce() -> T) -> T {
	while LOCK.swap(true, Acquire) {
		std::hint::spin_loop();
	}
	let r = f();
	LOCK.store(false, Release);
	r
}
impl Shared {
	// & whether it's all 0
	fn take(&self, l: Layout) -> (*mut u8, bool) {
		let n = size(l);
		locked(|| {
			let free = &FREE[n.trailing_zeros() as usize];
			let a = free.load(Relaxed);
			if a != 0 {
				let p = a as *mut usize;
				unsafe {
					free.store(*p, Relaxed);
					*p = 0;
				}
				return (p as *mut u8, n >= BIG);
			}
			let a = NEXT.load(Relaxed).next_multiple_of(n.min(4096));
			if a + n > END.load(Relaxed) {
				return (std::ptr::null_mut(), false);
			}
			NEXT.store(a + n, Relaxed);
			(a as *mut u8, true)
		})
	}
}
unsafe impl GlobalAlloc for Shared {
	unsafe fn alloc(&self, l: Layout) -> *mut u8 {
		if END.load(Relaxed) == 0 { unsafe { System.alloc(l) } } else { self.take(l).0 }
	}
	unsafe fn alloc_zeroed(&self, l: Layout) -> *mut u8 {
		if END.load(Relaxed) == 0 {
			return unsafe { System.alloc_zeroed(l) };
		}
		let (p, zero) = self.take(l);
		if !zero && !p.is_null() {
			unsafe { p.write_bytes(0, l.size()) };
		}
		p
	}
	unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
		let end = END.load(Relaxed);
		if end == 0 || !(end - SIZE..end).contains(&(p as usize)) {
			return unsafe { System.dealloc(p, l) };
		}
		let n = size(l);
		// gives the memory back, & then it's 0 again
		if n >= BIG {
			assert!(unsafe { madvise(p, n, 9) } == 0);
		}
		locked(|| {
			let free = &FREE[n.trailing_zeros() as usize];
			unsafe { *(p as *mut usize) = free.load(Relaxed) };
			free.store(p as usize, Relaxed);
		})
	}
}
