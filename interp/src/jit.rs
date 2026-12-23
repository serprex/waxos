// Runs the compiler in jit/, which is wasm itself. The host puts the code it gives where it can run
use crate::code::Catch;
use crate::native::Scope;
use crate::{Engine, Extern, Func, Instance, Module, Native, Result, Store, Trap, bail};
use alloc::string::String;
use alloc::vec::Vec;

pub enum Compiled {
	// the code, made for the place it was asked for, & what Module::compiled wants
	Code(Vec<u8>, Native),
	// it has what the compiler can't do yet
	Todo,
	// it's not valid, & why
	Bad(String),
}

pub struct Compiler {
	s: Store<()>,
	i: Instance,
}

impl Compiler {
	// m is what jit/jit-x86.wa assembles to
	pub fn new(e: &Engine, m: &Module) -> Result<Compiler> {
		let mut s = Store::new(e, ());
		let i = Instance::new(&mut s, m, &[])?;
		Ok(Compiler { s, i })
	}
	fn func(&self, n: &str) -> Result<Func> {
		match self.i.get_func(&self.s, n) {
			Some(f) => Ok(f),
			None => bail!("the compiler has no {n}"),
		}
	}
	fn global(&self, n: &str) -> usize {
		match self.i.get_export(&self.s, n) {
			Some(Extern::Global(g)) => g.get(&self.s).1[0] as u32 as usize,
			_ => 0,
		}
	}
	fn memory(&mut self) -> &mut [u8] {
		self.i.get_memory(&self.s, "memory").unwrap().data_and_store_mut(&mut self.s).0
	}
	// Has funcs of a module call each other through Core's list, for when some are left to the interpreter
	pub fn apart(&mut self) -> Result<()> {
		self.func("apart")?.call(&mut self.s, &[1]).map(|_| ())
	}
	// Compiles b. Its code will be base bytes into area, a multiple of 16 & not 0
	pub fn compile(&mut self, b: &[u8], area: *const u8, base: u32) -> Result<Compiled> {
		let at = self.func("room")?.call(&mut self.s, &[b.len() as u64])?[0] as u32 as usize;
		self.memory()[at..][..b.len()].copy_from_slice(b);
		let o = match self.func("compile")?.call(&mut self.s, &[at as u64, b.len() as u64, base as u64]) {
			Ok(o) => o[0] as u32 as usize,
			Err(e) => {
				let bad = if matches!(e.downcast_ref(), Some(Trap::Unreachable)) { self.global("bad") } else { 0 };
				return match bad {
					2 => Ok(Compiled::Todo),
					1 => {
						let (e, p) = (self.global("err"), self.global("at"));
						let t = self.memory()[e..].split(|c| *c == 0).next().unwrap();
						let t = String::from_utf8_lossy(t);
						Ok(Compiled::Bad(alloc::format!("{t} (at offset 0x{:x})", p as i64 - at as i64)))
					}
					_ => Err(e),
				};
			}
		};
		let m = self.memory();
		// the lists from OUT on, see jit.wa
		let g = |a: usize| u32::from_le_bytes(m[a..a + 4].try_into().unwrap());
		let list = |kind: usize| {
			let (n, a) = (g(o + kind), g(o + kind + 4) as usize);
			(0..n as usize).map(move |i| a + i * 16)
		};
		let at = g(o + 4) as usize;
		let code = m[at..][..g(o) as usize].to_vec();
		let catches = |p: u32| {
			let l = at + p as usize;
			let n = if p == 0 { 0 } else { g(l) as usize };
			(0..n).map(|i| l + 4 + i * 16).map(|c| Catch { tag: Some(g(c)).filter(|t| *t != !0), slot: g(c + 4), exn: g(c + 8) != 0, target: g(c + 12) }).collect()
		};
		let n = Native {
			area,
			enter: base | 1 << 31,
			starts: list(24).skip(g(o + 96) as usize).map(|f| g(f + 4)).collect(),
			scopes: list(80)
				.map(|s| Scope { func: g(s), slots: g(s + 4), around: Some(g(s + 8)).filter(|a| *a != !0), catches: catches(g(s + 12)) })
				.collect(),
		};
		Ok(Compiled::Code(code, n))
	}
}
