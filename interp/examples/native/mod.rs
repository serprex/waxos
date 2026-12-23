// Where compiled code goes, for spec.rs. The compiler runs on interp, or as what it made of itself
use interp::jit::{Compiled, Compiler};
use interp::{Engine, Module, Native};

// or on another kind of CPU, in QEMU
#[allow(dead_code)] // only spec.rs starts one
#[path = "../../../jit/qemu/machine.rs"]
pub mod machine;
#[global_allocator]
static ALLOC: machine::Shared = machine::Shared;

#[derive(Debug)]
pub enum Bad {
	#[allow(dead_code)]
	// the module is bad, & why
	Invalid(String),
	// it has what the compiler can't do yet
	Todo,
}

const AREA: usize = 1 << 28;

unsafe extern "C" {
	fn mmap(a: *mut u8, n: usize, prot: i32, flags: i32, fd: i32, off: i64) -> *mut u8;
}

pub struct Jit {
	c: Compiler,
	// where code goes, & how much of it is taken
	area: *mut u8,
	used: usize,
}

impl Jit {
	// wasm is the compiler. When itself, it's compiled by itself first
	pub fn new(wasm: &[u8], itself: bool) -> Jit {
		let e = Engine::new();
		// readable, writable & executable, as it's only for tests. Private & our own, with nothing there till it's used
		let area = match machine::get() {
			Some(_) => unsafe { std::alloc::alloc(std::alloc::Layout::from_size_align(AREA, 4096).unwrap()) },
			None => unsafe { mmap(std::ptr::null_mut(), AREA, 7, 0x4022, -1, 0) },
		};
		assert!(area as isize != -1 && !area.is_null());
		let c = Compiler::new(&e, &Module::new(&e, wasm).unwrap()).unwrap();
		let mut j = Jit { c, area, used: 16 };
		if itself {
			let (code, n) = j.make(wasm, 16).unwrap_or_else(|e| panic!("the compiler can't compile itself: {e:?}"));
			j.keep(&code);
			// SAFETY: it's for this module, & the area stays till we end
			j.c = Compiler::new(&e, &unsafe { Module::compiled(&e, wasm, n) }.unwrap()).unwrap();
			// for the same place, or it would differ
			assert!(j.make(wasm, 16).unwrap().0 == code, "the compiler gives other code when it's compiled by itself");
			println!("the compiler compiled itself, to {} bytes, & then gave the same", code.len());
		}
		j
	}
	// Has funcs of a module call each other through Core's list, for when some are left to the interpreter
	#[allow(dead_code)] // same.rs has no use for it
	pub fn apart(&mut self) {
		self.c.apart().unwrap();
	}
	// Compiles b, with its code put where it can run
	pub fn compile(&mut self, b: &[u8]) -> Result<Native, Bad> {
		let (code, n) = self.make(b, self.used)?;
		self.keep(&code);
		Ok(n)
	}
	fn make(&mut self, b: &[u8], base: usize) -> Result<(Vec<u8>, Native), Bad> {
		match self.c.compile(b, self.area, base as u32).unwrap_or_else(|e| panic!("the compiler: {e:?}")) {
			Compiled::Code(c, n) => Ok((c, n)),
			Compiled::Todo => Err(Bad::Todo),
			Compiled::Bad(why) => Err(Bad::Invalid(why)),
		}
	}
	fn keep(&mut self, code: &[u8]) {
		assert!(self.used + code.len() < AREA);
		// SAFETY: that's free, & code is made to run right there
		unsafe {
			let to = self.area.add(self.used);
			match machine::get() {
				Some(m) => m.code(code.as_ptr(), to, code.len()),
				None => std::ptr::copy_nonoverlapping(code.as_ptr(), to, code.len()),
			}
		}
		self.used = (self.used + code.len()).next_multiple_of(16);
	}
}
