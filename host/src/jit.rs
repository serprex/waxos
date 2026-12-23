// Compiles programs with the compiler in jit/, when WAXJIT names it: what `wa jit/jit-x86.wa` makes. What it can't do yet
// is interpreted. Only on Linux so far: in waxos it needs an area of its own that's near all code
use interp::jit::{Compiled, Compiler};
use interp::{Engine, Module, Result, bail};
use std::sync::{Mutex, OnceLock};

// Addresses set aside for code, as places in it are 31 bits. Memory is only used for what's there
const AREA: usize = 1 << 30;
const PAGE: usize = 4096;

struct Jit {
	c: Compiler,
	area: *mut u8,
	used: usize,
}
// SAFETY: the area is ours, & is only written with JIT locked
unsafe impl Send for Jit {}

// None when there's no WAXJIT
static JIT: OnceLock<Option<Mutex<Jit>>> = OnceLock::new();

fn new(file: &std::path::Path) -> Result<Jit> {
	let wasm = std::fs::read(file)?;
	// one of its own, so ticks don't reach it
	let e = Engine::new();
	let c = Compiler::new(&e, &Module::new(&e, &wasm)?)?;
	// SAFETY: it's new addresses
	let area = unsafe { libc::mmap(std::ptr::null_mut(), AREA, libc::PROT_NONE, libc::MAP_PRIVATE | libc::MAP_ANONYMOUS | libc::MAP_NORESERVE, -1, 0) };
	if area == libc::MAP_FAILED {
		return Err(std::io::Error::last_os_error().into());
	}
	Ok(Jit { c, area: area as *mut u8, used: PAGE })
}

impl Jit {
	// Puts code after what's there. It's never writable once it can run. Nothing takes it away again, as wasm may be in it
	fn put(&mut self, code: &[u8]) -> Result<()> {
		let len = code.len().next_multiple_of(PAGE);
		// SAFETY: these pages have nothing yet
		unsafe {
			let at = self.area.add(self.used);
			let may = |p| if libc::mprotect(at as *mut _, len, p) == 0 { Ok(()) } else { Err(std::io::Error::last_os_error()) };
			may(libc::PROT_READ | libc::PROT_WRITE)?;
			std::ptr::copy_nonoverlapping(code.as_ptr(), at, code.len());
			may(libc::PROT_READ | libc::PROT_EXEC)?;
		}
		self.used += len;
		Ok(())
	}
	// None is for the interpreter
	fn module(&mut self, e: &Engine, wasm: &[u8]) -> Result<Option<Module>> {
		let (code, n) = match self.c.compile(wasm, self.area, self.used as u32)? {
			Compiled::Code(c, n) => (c, n),
			Compiled::Todo => return Ok(None),
			Compiled::Bad(why) => {
				// the interpreter has to find it bad too, & its error is the one to show
				Module::new(e, wasm)?;
				bail!("the compiler refuses what the interpreter doesn't: {why}");
			}
		};
		if code.len() > AREA - self.used {
			return Ok(None);
		}
		self.put(&code)?;
		// SAFETY: the code is of this wasm & stays there
		unsafe { Module::compiled(e, wasm, n) }.map(Some)
	}
}

pub fn module(e: &Engine, wasm: &[u8]) -> Result<Module> {
	let jit = JIT.get_or_init(|| {
		let file = std::env::var_os("WAXJIT").filter(|f| !f.is_empty())?;
		match new(file.as_ref()) {
			Ok(j) => Some(Mutex::new(j)),
			Err(e) => {
				eprintln!("waxhost: WAXJIT={}: {e:?}", file.display());
				std::process::exit(1)
			}
		}
	});
	if let Some(j) = jit
		&& let Some(m) = j.lock().unwrap().module(e, wasm)?
	{
		return Ok(m);
	}
	Module::new(e, wasm)
}
