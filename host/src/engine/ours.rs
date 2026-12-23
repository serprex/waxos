// What wasi.rs needs of an engine, from our own interpreter
pub use interp::{AsContextMut, Caller, Engine, Extern, Func, Instance, Linker, Memory, Module, ResourceLimiter, Result, Store, bail};
use interp::{Global, ValType};
use std::sync::{Arc, OnceLock};

pub fn engine() -> Result<Engine> {
	Ok(Engine::new())
}

pub use crate::jit::module;

// Has f called in each running program after a tick. An error ends it
pub fn on_tick<T: 'static>(s: &mut Store<T>, f: fn() -> Result<()>) {
	s.on_tick(f);
}

pub fn start<T: 'static>(s: &mut Store<T>, i: Instance) -> Result<()> {
	match i.get_func(&*s, "_start") {
		Some(f) if f.ty(&*s) == (Vec::new(), Vec::new()) => f.call(s, &[]).map(|_| ()),
		_ => bail!("program has no _start"),
	}
}

pub fn imports(m: &Module) -> Vec<(String, String)> {
	m.imports().map(|(m, n)| (m.into(), n.into())).collect()
}

// A global i32 that doesn't change
pub fn base(s: impl AsContextMut, v: i32) -> Result<Extern> {
	Ok(Extern::Global(Global::new(s, ValType::I32, false, v as u32 as u64)))
}

// Gives e as import i of m wants it. A func whose type differs, as when wawk's assembler puts all
// of a module's types in one rec group, is made one of that type
pub fn fit(s: impl AsContextMut, m: &Module, i: usize, e: Extern) -> Result<Extern> {
	Ok(if let Extern::Func(f) = e { Extern::Func(f.fit(s, m, i)) } else { e })
}

// f with the type of another
pub fn like(s: impl AsContextMut, f: Func, l: Func) -> Func {
	f.like(s, l)
}

// The instance that called the host
pub fn caller<T: 'static>(c: &Caller<T>) -> Option<Instance> {
	c.instance()
}

// f, import i of m, in a way that cur says who called it, which me will be. Here caller knows
pub fn told<S: AsContextMut>(
	_: S,
	_: &Module,
	_: usize,
	f: Extern,
	_: Arc<OnceLock<Instance>>,
	_: fn(&mut S::Data) -> &mut Option<Instance>,
) -> Result<Extern> {
	Ok(f)
}
