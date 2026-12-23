// The same from wasmtime, to compare ours with
pub use wasmtime::{AsContextMut, Caller, Engine, Extern, Func, Instance, Linker, Memory, Module, ResourceLimiter, Result, Store, bail};
use std::sync::{Arc, OnceLock};
use wasmtime::{Config, ExternType, Global, GlobalType, Mutability, Val, ValType};

pub fn engine() -> Result<Engine> {
	let mut c = Config::new();
	c.wasm_gc(true)
		.wasm_function_references(true)
		.wasm_exceptions(true)
		.wasm_tail_call(true)
		// loops & calls check whether there was a tick, for signals
		.epoch_interruption(true)
		// waxos has no signals: bounds & stack checks are done by the code itself
		.signals_based_traps(false)
		.memory_reservation(0)
		.memory_guard_size(0)
		.memory_reservation_for_growth(1 << 20)
		.gc_heap_reservation(0)
		.gc_heap_guard_size(0)
		.gc_heap_reservation_for_growth(1 << 20)
		.async_stack_size(8 << 20)
		.max_wasm_stack(4 << 20);
	Engine::new(&c)
}

pub fn module(e: &Engine, wasm: &[u8]) -> Result<Module> {
	Module::new(e, wasm)
}

pub fn on_tick<T: 'static>(s: &mut Store<T>, f: fn() -> Result<()>) {
	s.set_epoch_deadline(1);
	s.epoch_deadline_callback(move |_| f().map(|_| wasmtime::UpdateDeadline::Continue(1)));
}

pub fn start<T: 'static>(s: &mut Store<T>, i: Instance) -> Result<()> {
	i.get_typed_func::<(), ()>(&mut *s, "_start")?.call(s, ())
}

pub fn imports(m: &Module) -> Vec<(String, String)> {
	m.imports().map(|i| (i.module().into(), i.name().into())).collect()
}

pub fn base(s: impl AsContextMut, v: i32) -> Result<Extern> {
	Ok(Global::new(s, GlobalType::new(ValType::I32, Mutability::Const), Val::I32(v))?.into())
}

pub fn fit(mut s: impl AsContextMut, m: &Module, i: usize, e: Extern) -> Result<Extern> {
	let ty = m.imports().nth(i).map(|i| i.ty());
	Ok(match (e, ty) {
		(Extern::Func(f), Some(ExternType::Func(ft))) if !f.ty(&s).matches(&ft) => Func::new(&mut s, ft, move |mut c, a, r| f.call(&mut c, a, r)).into(),
		(e, _) => e,
	})
}

pub fn like(mut s: impl AsContextMut, f: Func, l: Func) -> Func {
	let ty = l.ty(&s);
	if f.ty(&s).matches(&ty) { f } else { Func::new(&mut s, ty, move |mut c, a, r| f.call(&mut c, a, r)) }
}

pub fn caller<T: 'static>(_: &Caller<T>) -> Option<Instance> {
	None
}

pub fn told<S: AsContextMut>(
	mut s: S,
	m: &Module,
	i: usize,
	f: Extern,
	me: Arc<OnceLock<Instance>>,
	cur: fn(&mut S::Data) -> &mut Option<Instance>,
) -> Result<Extern> {
	let (Extern::Func(f), Some(ExternType::Func(ft))) = (f, m.imports().nth(i).map(|i| i.ty())) else { bail!("it's a func") };
	Ok(Func::new(&mut s, ft, move |mut c, a, r| {
		let prev = std::mem::replace(cur(c.data_mut()), me.get().copied());
		let res = f.call(&mut c, a, r);
		*cur(c.data_mut()) = prev;
		res
	})
	.into())
}
