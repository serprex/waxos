// A wasm interpreter: 3.0 without threads. It's laid out so a JIT & fork can come later, see plans/multi.md & plans/fork.md
//   module.rs   reads a module
//   compile.rs  checks its code & makes what run.rs runs, which code.rs describes
//   jit.rs      runs the compiler in jit/, which gives machine code
//   native.rs   runs that code, which can be mixed with ours
//   core.rs     the state of running programs, heap.rs their GC objects
//   here        what the host uses, shaped as wasmtime's API is, so waxhost can run on either
#![no_std]
// wasm's own floats compare this way
#![allow(clippy::eq_op, clippy::missing_safety_doc)]
extern crate alloc;

mod bulk;
mod code;
mod compile;
mod core;
mod heap;
pub mod jit;
mod module;
mod native;
mod num;
mod run;
mod simd;
mod types;

use crate::core::{Core, Frame, Global as GlobalInst, HOST_INST, Inst, Mem, PAGE, TOP, Table as TableInst, Tag};
use crate::code::{Op, heap_code, word, word32};
use crate::module::{Body, GlobalType, Import, Init, Kind, MemType, Mod, Mode, TableType};
use crate::run::Ev;
use ::core::fmt;
use ::core::sync::atomic::{AtomicU64, Ordering};
use alloc::boxed::Box;
use alloc::collections::BTreeMap;
use alloc::string::{String, ToString};
use alloc::sync::Arc;
use alloc::vec::Vec;
use alloc::vec;
#[cfg(feature = "mix")]
pub use native::ELSEWHERE;
pub use native::Native;
pub use types::{Heap, ValType};
use types::{Comp, FuncType, HOST, SubType};

// Why wasm stopped

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Trap {
	Unreachable,
	DivideByZero,
	Overflow,
	BadConversion,
	Memory,
	Table,
	Array,
	Undefined,
	Uninitialized,
	Signature,
	Null,
	NullI31,
	Cast,
	Stack,
	HeapFull,
}

impl fmt::Display for Trap {
	fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
		write!(f, "wasm trap: ")?;
		f.write_str(match self {
			Trap::Unreachable => "unreachable",
			Trap::DivideByZero => "integer divide by zero",
			Trap::Overflow => "integer overflow",
			Trap::BadConversion => "invalid conversion to integer",
			Trap::Memory => "out of bounds memory access",
			Trap::Table => "out of bounds table access",
			Trap::Array => "out of bounds array access",
			Trap::Undefined => "undefined element",
			Trap::Uninitialized => "uninitialized element",
			Trap::Signature => "indirect call type mismatch",
			Trap::Null => "null reference",
			Trap::NullI31 => "null i31 reference",
			Trap::Cast => "cast failure",
			Trap::Stack => "call stack exhausted",
			Trap::HeapFull => "GC heap out of memory",
		})
	}
}
impl ::core::error::Error for Trap {}

// An exception nothing caught
#[derive(Debug)]
pub struct Thrown;
impl fmt::Display for Thrown {
	fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
		f.write_str("uncaught exception")
	}
}
impl ::core::error::Error for Thrown {}

#[derive(Debug)]
struct Message(String);
impl fmt::Display for Message {
	fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
		f.write_str(&self.0)
	}
}
impl ::core::error::Error for Message {}

// Any error, & the wasm funcs it came through
pub struct Error(Box<(Box<dyn ::core::error::Error + Send + Sync>, String)>);

impl Error {
	pub fn msg(s: impl fmt::Display) -> Error {
		Message(s.to_string()).into()
	}
	pub fn is<E: ::core::error::Error + 'static>(&self) -> bool {
		self.0.0.is::<E>()
	}
	pub fn downcast_ref<E: ::core::error::Error + 'static>(&self) -> Option<&E> {
		self.0.0.downcast_ref()
	}
}
impl<E: ::core::error::Error + Send + Sync + 'static> From<E> for Error {
	fn from(e: E) -> Error {
		Error(Box::new((Box::new(e), String::new())))
	}
}
impl fmt::Display for Error {
	fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
		write!(f, "{}", self.0.0)
	}
}
impl fmt::Debug for Error {
	fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
		write!(f, "{}{}", self.0.0, self.0.1)
	}
}

pub type Result<T, E = Error> = ::core::result::Result<T, E>;

#[macro_export]
macro_rules! bail {
	($($t:tt)*) => { return Err($crate::Error::msg($crate::format!($($t)*))) };
}
#[doc(hidden)]
pub use alloc::format;

// What all threads share: a count of ticks. Running wasm looks at it on loops & calls
#[derive(Clone, Default)]
pub struct Engine(Arc<AtomicU64>);

impl Engine {
	pub fn new() -> Engine {
		Engine::default()
	}
	pub fn increment_epoch(&self) {
		self.0.fetch_add(1, Ordering::Relaxed);
	}
}

// Checked & compiled wasm. It never changes, so any number of stores can use it
#[derive(Clone)]
pub struct Module(Arc<Mod>);

impl Module {
	pub fn new(_: &Engine, wasm: &[u8]) -> Result<Module> {
		module::parse(wasm, &|_, start| start).map(|m| Module(Arc::new(m))).map_err(Error::msg)
	}
	// The same with compiled code. n has to be what jit/ gives for this very wasm, & its code has to stay for good
	pub unsafe fn compiled(_: &Engine, wasm: &[u8], n: Native) -> Result<Module> {
		let mut m = module::parse(wasm, &|i, start| if n.starts[i] == 0 { start } else { n.starts[i] }).map_err(Error::msg)?;
		m.native = Some(n);
		Ok(Module(Arc::new(m)))
	}
	// The same with funcs that pick says run as compiled ones do, but on a second copy of the interpreter. Not for a store
	// that has compiled ones too
	#[cfg(feature = "mix")]
	pub fn mixed(_: &Engine, wasm: &[u8], pick: &dyn Fn(usize) -> bool) -> Result<Module> {
		let place = |i, start| if pick(i) { start | crate::core::TOP } else { start };
		module::parse(wasm, &place).map(|m| Module(Arc::new(m))).map_err(Error::msg)
	}
	// The module & name of each import
	pub fn imports(&self) -> impl Iterator<Item = (&str, &str)> {
		self.0.imports.iter().map(|(m, n, _)| (&**m, &**n))
	}
}

// Decides how large a program's memories, tables & GC heap get. Sizes are in bytes, or entries for a table
pub trait ResourceLimiter {
	fn memory_growing(&mut self, from: usize, to: usize, max: Option<usize>) -> Result<bool>;
	fn table_growing(&mut self, from: usize, to: usize, max: Option<usize>) -> Result<bool>;
}

type HostFn<T> = Arc<dyn Fn(Caller<'_, T>, &mut [u64]) -> Result<()> + Send + Sync>;
type Limiter<T> = Box<dyn (FnMut(&mut T) -> &mut dyn ResourceLimiter) + Send + Sync>;

struct Host<T> {
	call: HostFn<T>,
	// slots for its args or its results, whichever are more
	slots: u32,
}

pub struct Inner<T> {
	c: Core,
	data: T,
	engine: Engine,
	hosts: Vec<Host<T>>,
	limiter: Option<Limiter<T>>,
	tick: Option<Box<dyn FnMut() -> Result<()> + Send + Sync>>,
	// what the types of modules seen before are here, by the module's address
	merged: BTreeMap<usize, (Module, Arc<Vec<u32>>)>,
	#[cfg(feature = "mix")]
	mix: Mix,
}

// For tests
#[cfg(feature = "mix")]
#[derive(Default)]
pub struct Mix {
	// has each check for a tick stop, & then all that can move does
	pub hard: bool,
	pub stops: usize,
	// how often it went from one kind of code to the other
	pub went: usize,
}

// Instances & all they have, with the host's data
pub struct Store<T>(Box<Inner<T>>);

// What a func of the host's gets: the store, & the instance that called it
pub struct Caller<'a, T> {
	s: &'a mut Inner<T>,
	inst: Option<Instance>,
}

pub trait AsContext {
	type Data: 'static;
	fn as_context(&self) -> &Inner<Self::Data>;
}
pub trait AsContextMut: AsContext {
	fn as_context_mut(&mut self) -> &mut Inner<Self::Data>;
}
impl<T: 'static> AsContext for Store<T> {
	type Data = T;
	fn as_context(&self) -> &Inner<T> {
		&self.0
	}
}
impl<T: 'static> AsContextMut for Store<T> {
	fn as_context_mut(&mut self) -> &mut Inner<T> {
		&mut self.0
	}
}
impl<T: 'static> AsContext for Inner<T> {
	type Data = T;
	fn as_context(&self) -> &Inner<T> {
		self
	}
}
impl<T: 'static> AsContextMut for Inner<T> {
	fn as_context_mut(&mut self) -> &mut Inner<T> {
		self
	}
}
impl<T: 'static> AsContext for Caller<'_, T> {
	type Data = T;
	fn as_context(&self) -> &Inner<T> {
		self.s
	}
}
impl<T: 'static> AsContextMut for Caller<'_, T> {
	fn as_context_mut(&mut self) -> &mut Inner<T> {
		self.s
	}
}
impl<C: AsContext> AsContext for &C {
	type Data = C::Data;
	fn as_context(&self) -> &Inner<C::Data> {
		(**self).as_context()
	}
}
impl<C: AsContext> AsContext for &mut C {
	type Data = C::Data;
	fn as_context(&self) -> &Inner<C::Data> {
		(**self).as_context()
	}
}
impl<C: AsContextMut> AsContextMut for &mut C {
	fn as_context_mut(&mut self) -> &mut Inner<C::Data> {
		(**self).as_context_mut()
	}
}

impl<T: 'static> Caller<'_, T> {
	pub fn data(&self) -> &T {
		&self.s.data
	}
	pub fn data_mut(&mut self) -> &mut T {
		&mut self.s.data
	}
	pub fn engine(&self) -> &Engine {
		&self.s.engine
	}
	pub fn instance(&self) -> Option<Instance> {
		self.inst
	}
}

impl<T: 'static> Store<T> {
	pub fn new(e: &Engine, data: T) -> Store<T> {
		let c = Core::new(e.0.clone());
		Store(Box::new(Inner { c, data, engine: e.clone(), hosts: Vec::new(), limiter: None, tick: None, merged: BTreeMap::new(), #[cfg(feature = "mix")] mix: Mix::default() }))
	}
	#[cfg(feature = "mix")]
	pub fn mix(&mut self) -> &mut Mix {
		&mut self.0.mix
	}
	pub fn data(&self) -> &T {
		&self.0.data
	}
	pub fn data_mut(&mut self) -> &mut T {
		&mut self.0.data
	}
	pub fn into_data(self) -> T {
		self.0.data
	}
	pub fn limiter(&mut self, f: impl (FnMut(&mut T) -> &mut dyn ResourceLimiter) + Send + Sync + 'static) {
		self.0.limiter = Some(Box::new(f));
	}
	// Called while wasm runs, soon after each tick. An error ends the program
	pub fn on_tick(&mut self, f: impl FnMut() -> Result<()> + Send + Sync + 'static) {
		self.0.tick = Some(Box::new(f));
	}
}

impl<T: 'static> Inner<T> {
	pub fn engine(&self) -> &Engine {
		&self.engine
	}

	fn may_grow(&mut self, table: bool, from: usize, to: usize, max: Option<usize>) -> Result<bool> {
		let Some(l) = &mut self.limiter else { return Ok(max.is_none_or(|m| to <= m)) };
		let l = l(&mut self.data);
		if table { l.table_growing(from, to, max) } else { l.memory_growing(from, to, max) }
	}

	// Grows memory m by n pages, giving how many it had
	fn grow_memory(&mut self, m: u32, n: u64) -> Result<Option<u64>> {
		let m = &self.c.mems[m as usize];
		let i = m as *const Mem;
		let from = m.len;
		let max = m.ty.max.unwrap_or(1 << 48).min(if m.ty.wide { 1 << 48 } else { 1 << 16 });
		let pages = (from / PAGE) as u64;
		let Some(to) = pages.checked_add(n).filter(|t| *t <= max) else { return Ok(None) };
		let Some(to) = (to as usize).checked_mul(PAGE) else { return Ok(None) };
		// it's the same memory after, as may_grow can't get at them
		let at = (i as usize - self.c.mems.as_ptr() as usize) / size_of::<Mem>();
		if !self.may_grow(false, from, to, (max as usize).checked_mul(PAGE))? || !self.c.mems[at].grow(to) {
			return Ok(None);
		}
		self.c.mem_moved(at);
		Ok(Some(pages))
	}
	fn grow_table(&mut self, t: u32, n: u64, v: u32) -> Result<Option<u64>> {
		let tab = &self.c.tables[t as usize];
		let from = tab.items.len();
		let max = tab.ty.max.unwrap_or(u32::MAX as u64).min(u32::MAX as u64);
		let Some(to) = (from as u64).checked_add(n).filter(|t| *t <= max) else { return Ok(None) };
		if !self.may_grow(true, from, to as usize, Some(max as usize))? {
			return Ok(None);
		}
		Ok(Some(self.c.grow_table(t, n, v)?).filter(|v| *v != !0))
	}
	// Finds room for an object of n bytes: collects if it's time, else grows the heap
	fn room(&mut self, n: usize) -> Result<()> {
		let mut tried = self.c.heap.full(n);
		if tried {
			self.c.collect();
		}
		while let Some((least, most)) = self.c.heap.need(n) {
			let from = self.c.heap.size();
			// by half, or by less when that's over the limit
			let mut grown = false;
			for s in 1..6 {
				let to = (from + (from >> s)).min(most).max(least).next_multiple_of(heap::BLOCK);
				if self.may_grow(false, from, to, None)? && self.c.heap.grow(to) {
					grown = true;
					break;
				}
			}
			if grown {
				break;
			}
			if tried {
				return Err(Trap::HeapFull.into());
			}
			self.c.collect();
			tried = true;
		}
		Ok(())
	}

	// Has the error say where wasm was
	fn trace(&self, e: Error, from: usize) -> Error {
		if !e.is::<Trap>() || !e.0.1.is_empty() {
			return e;
		}
		let c = &self.c;
		let mut e = e;
		let now = Frame { pc: c.pc, fp: c.fp, inst: c.inst };
		for (n, f) in [now].iter().chain(c.frames[from..].iter().rev()).enumerate() {
			if f.inst == HOST_INST {
				break;
			}
			if n == 20 {
				e.0.1.push_str("\n    ..");
				break;
			}
			let m = &c.insts[f.inst as usize].m;
			// the interpreter has gone past the op
			let place = if m.native.is_some() && f.pc & TOP != 0 { f.pc } else { f.pc - 1 };
			let Some((b, _)) = c.scope(f.inst, place) else { continue };
			let i = b + m.nfuncs as u32;
			e.0.1.push_str(&m.names.get(&i).map_or_else(|| format!("\n    in func {i}"), |n| format!("\n    in {n}")));
		}
		e
	}

	// Calls a func with args in slots, giving n slots of results
	fn invoke(&mut self, f: u32, args: &[u64], n: usize) -> Result<Vec<u64>> {
		let f = self.c.funcs[f as usize];
		if f.inst == HOST_INST {
			let mut v = args.to_vec();
			v.resize(n.max(args.len()), 0);
			let call = self.hosts[f.at as usize].call.clone();
			call(Caller { s: self, inst: None }, &mut v)?;
			v.truncate(n);
			return Ok(v);
		}
		self.start(f.inst, f.at, args, n)
	}
	fn start(&mut self, inst: u32, at: u32, args: &[u64], n: usize) -> Result<Vec<u64>> {
		let c = &mut self.c;
		let was = (c.pc, c.fp, c.inst, c.top);
		let depth = c.frames.len();
		let base = c.top as usize;
		if !c.grow_stack(base + args.len().max(n)) || !c.push_frame(Frame { pc: 0, fp: 0, inst: HOST_INST }) {
			return Err(Trap::Stack.into());
		}
		c.stack[base..base + args.len()].copy_from_slice(args);
		(c.pc, c.fp, c.inst) = (at, base as u32, inst);
		let r = self.drive();
		let r = match r {
			Ok(()) => Ok(self.c.stack[self.c.fp as usize..][..n].to_vec()),
			Err(e) => Err(self.trace(e, depth)),
		};
		let c = &mut self.c;
		c.frames.truncate(depth);
		(c.pc, c.fp, c.inst, c.top) = was;
		r
	}
	// Runs until the first func returns, doing what run asks for on the way
	fn drive(&mut self) -> Result<()> {
		loop {
			#[cfg(feature = "mix")]
			if self.mix.hard {
				self.mix.stops += 1;
				self.engine.increment_epoch();
				// a loop that goes round a million times needs it only now & then
				if (self.mix.stops < 3000 || self.mix.stops % 64 == 0) && self.c.stack.len() < 1 << 16 {
					self.c.shake();
				}
			}
			let c = &mut self.c;
			// SAFETY: there's a frame of checked code to run
			let e = unsafe {
				match c.pc & TOP {
					0 => run::run::<0>(c),
					#[cfg(feature = "mix")]
					_ if c.insts[c.inst as usize].m.native.is_none() => run::run::<TOP>(c),
					_ => native::run(c),
				}
			};
			match e {
				Ev::Go => {
					#[cfg(feature = "mix")]
					{
						self.mix.went += 1;
					}
				}
				Ev::Done => return Ok(()),
				Ev::Host(h, at) => {
					let h = &self.hosts[h as usize];
					let (call, n) = (h.call.clone(), h.slots as usize);
					let mut small = [0; 16];
					let mut large = Vec::new();
					let v = if n <= 16 {
						&mut small[..n]
					} else {
						large.resize(n, 0);
						&mut large
					};
					let at = at as usize;
					v.copy_from_slice(&self.c.stack[at..at + n]);
					self.c.top = (at + n) as u32;
					let inst = Some(Instance(self.c.inst));
					call(Caller { s: self, inst }, v)?;
					self.c.stack[at..at + n].copy_from_slice(v);
				}
				Ev::Tick => {
					if let Some(t) = &mut self.tick {
						t()?;
					}
				}
				Ev::Heap(n) => self.room(n)?,
				Ev::Memory(m, n, to) => {
					let none = if self.c.mems[m as usize].ty.wide { !0 } else { u32::MAX as u64 };
					self.c.stack[to as usize] = self.grow_memory(m, n)?.unwrap_or(none);
				}
				Ev::Table(t, at) => {
					let at = at as usize;
					let wide = self.c.tables[t as usize].ty.wide;
					let none = if wide { !0 } else { u32::MAX as u64 };
					let n = self.c.stack[at + 1] & none;
					self.c.stack[at] = self.grow_table(t, n, self.c.stack[at] as u32)?.unwrap_or(none);
				}
				Ev::Trap(t) => return Err(t.into()),
				Ev::Thrown => return Err(Thrown.into()),
			}
		}
	}

	fn merge(&mut self, m: &Module) -> Arc<Vec<u32>> {
		let at = Arc::as_ptr(&m.0) as usize;
		if let Some(t) = self.merged.get(&at) {
			return t.1.clone();
		}
		let t = Arc::new(self.c.types.merge(&m.0.types));
		self.merged.insert(at, (m.clone(), t.clone()));
		t
	}

	// The type of a func alone in its group
	fn func_type(&mut self, params: Vec<ValType>, results: Vec<ValType>) -> u32 {
		self.c.types.add(vec![SubType { last: true, sup: None, near: false, comp: Comp::Func(FuncType { params, results }) }])
	}
	fn add_host(&mut self, ty: u32, call: HostFn<T>) -> Func {
		let f = self.c.types.func(ty).unwrap();
		let slots = types::width(&f.params).max(types::width(&f.results));
		self.hosts.push(Host { call, slots });
		self.c.funcs.push(core::Func { ty, inst: HOST_INST, at: self.hosts.len() as u32 - 1 });
		Func(self.c.funcs.len() as u32 - 1)
	}

	// f as a func of type ty. Refs whose types aren't known to fit are checked as they go through, by a func made for it
	fn retype(&mut self, f: Func, ty: u32) -> Func {
		let r = &self.c.types;
		let have = self.c.funcs[f.0 as usize].ty;
		if r.sub_type(have, ty) {
			return f;
		}
		let (Some(a), Some(b)) = (r.func(have), r.func(ty)) else { return f };
		let mut m = Mod::new();
		let mut types = Vec::new();
		// casts for values of types a, in slots from `at` on, that have to be of types b
		let mut casts = |a: &[ValType], b: &[ValType], mut at: u32, code: &mut Vec<u64>| {
			for (a, b) in a.iter().zip(b) {
				match (*a, *b) {
					_ if r.sub(*a, *b) => {}
					(ValType::Ref(_, h), ValType::Ref(null, to)) if r.top(h) == r.top(to) => {
						let to = if let Heap::Type(t) = to {
							types.push(t);
							Heap::Type(types.len() as u32 - 1)
						} else {
							to
						};
						code.push(word(Op::Cast, at as u16, null as u16, 0));
						code.push(heap_code(to) as u64);
					}
					_ => return false,
				}
				at += a.width();
			}
			a.len() == b.len()
		};
		let (np, nr) = (types::width(&a.params), types::width(&a.results));
		let start = m.code.len() as u32;
		m.code.push(word(Op::Enter, np as u16, np as u16, (np + np.max(nr)) as u16));
		let ok = casts(&b.params, &a.params, 0, &mut m.code);
		for i in 0..np {
			m.code.push(word(Op::Copy, (np + i) as u16, i as u16, 0));
		}
		m.code.push(word32(Op::CallI, np as u16, 0));
		if !ok || !casts(&a.results, &b.results, np, &mut m.code) || np + np.max(nr) > 0xffff {
			return self.add_host(ty, Arc::new(|_, _| bail!("this func has another type")));
		}
		// with no casts it needs no code, & the host then sees who called
		if m.code.len() == start as usize + np as usize + 2 {
			self.c.funcs.push(core::Func { ty, ..self.c.funcs[f.0 as usize] });
			return Func(self.c.funcs.len() as u32 - 1);
		}
		m.code.push(word(Op::RetN, np as u16, nr as u16, 0));
		m.bodies.push(Body { start, end: m.code.len() as u32, place: start });
		m.nfuncs = 1;
		m.names.insert(1, "a check of another module's types".into());
		let inst = Inst { types, funcs: vec![f.0], ..Inst::new(Arc::new(m)) };
		self.c.funcs.push(core::Func { ty, inst: self.c.insts.len() as u32, at: start });
		self.c.add_inst(inst);
		Func(self.c.funcs.len() as u32 - 1)
	}

	fn check(&self, i: &Import, e: Extern, map: &[u32]) -> bool {
		let mut m = |t: u32| map[t as usize];
		let c = &self.c;
		// a size now & at most, against those asked for
		let fits = |min: u64, max: Option<u64>, now: u64, most: Option<u64>| now >= min && max.is_none_or(|m| most.is_some_and(|n| n <= m));
		match (*i, e) {
			(Import::Func(t), Extern::Func(f)) => c.types.sub_type(c.funcs[f.0 as usize].ty, m(t)),
			(Import::Table(t), Extern::Table(e)) => {
				let e = &c.tables[e.0 as usize];
				e.ty.elem == t.elem.map(&mut m) && e.ty.wide == t.wide && fits(t.min, t.max, e.items.len() as u64, e.ty.max)
			}
			(Import::Memory(t), Extern::Memory(e)) => {
				let e = &c.mems[e.0 as usize];
				e.ty.wide == t.wide && fits(t.min, t.max, (e.len / PAGE) as u64, e.ty.max)
			}
			(Import::Global(g), Extern::Global(e)) => {
				let e = c.globals[e.0 as usize].ty;
				let t = g.ty.map(&mut m);
				e.mutable == g.mutable && if g.mutable { e.ty == t } else { c.types.sub(e.ty, t) }
			}
			(Import::Tag(t), Extern::Tag(e)) => c.tags[e.0 as usize].ty == m(t),
			_ => false,
		}
	}

	fn init(&mut self, inst: u32, i: Init, slots: usize) -> Result<[u64; 2]> {
		if let Some(v) = bulk::known(i, &self.c.insts[inst as usize].funcs) {
			return Ok([v, 0]);
		}
		let Init::Code(at) = i else { unreachable!() };
		let v = self.start(inst, at, &[], slots)?;
		Ok([v[0], v.get(1).copied().unwrap_or(0)])
	}

	fn add_memory(&mut self, ty: MemType) -> Result<u32> {
		let n = usize::try_from(ty.min).ok().and_then(|n| n.checked_mul(PAGE));
		let max = ty.max.map(|m| (m as usize).saturating_mul(PAGE));
		match n {
			Some(n) if self.may_grow(false, 0, n, max)? => {}
			_ => bail!("memory of {} pages is over the limit", ty.min),
		}
		let Some(m) = Mem::new(ty) else { bail!("no room for a memory of {} pages", ty.min) };
		self.c.mems.push(m);
		let i = self.c.mems.len() - 1;
		self.c.mem_moved(i);
		Ok(i as u32)
	}
	fn add_table(&mut self, ty: TableType) -> Result<u32> {
		let max = ty.max.map(|m| m as usize);
		if ty.min > u32::MAX as u64 || !self.may_grow(true, 0, ty.min as usize, max)? {
			bail!("table of {} is over the limit", ty.min);
		}
		self.c.tables.push(TableInst { items: Vec::new(), ty });
		let i = self.c.tables.len() as u32 - 1;
		if self.c.grow_table(i, ty.min, 0)? == !0 {
			bail!("no room for a table of {}", ty.min);
		}
		Ok(i)
	}

	fn instantiate(&mut self, module: &Module, ext: &[Extern]) -> Result<Instance> {
		let m = module.0.clone();
		let map = self.merge(module);
		let mut inst = Inst {
			types: map.to_vec(),
			tids: if m.native.is_some() { m.tids.iter().map(|t| map[*t as usize]).collect() } else { Vec::new() },
			gbase: self.c.gslots.len() as u32,
			elems: m.elems.iter().map(|_| Vec::new()).collect(),
			datas: vec![false; m.datas.len()],
			..Inst::new(m.clone())
		};
		if ext.len() != m.imports.len() {
			bail!("expected {} imports, got {}", m.imports.len(), ext.len());
		}
		for ((mn, n, i), e) in m.imports.iter().zip(ext) {
			if !self.check(i, *e, &map) {
				bail!("incompatible import type for `{mn}::{n}`");
			}
			match *e {
				Extern::Func(f) => inst.funcs.push(f.0),
				Extern::Table(t) => inst.tables.push(t.0),
				Extern::Memory(m) => inst.mems.push(m.0),
				Extern::Global(g) => {
					inst.globals.push(g.0);
					inst.gslot.push(self.c.globals[g.0 as usize].slot);
				}
				Extern::Tag(t) => inst.tags.push(t.0),
			}
		}
		let me = self.c.insts.len() as u32;
		let mut to = |t: u32| map[t as usize];
		for (b, t) in m.bodies.iter().zip(&m.funcs[m.nfuncs..]) {
			inst.funcs.push(self.c.funcs.len() as u32);
			self.c.funcs.push(core::Func { ty: to(*t), inst: me, at: b.place });
		}
		for t in &m.tables[inst.tables.len()..] {
			inst.tables.push(self.add_table(TableType { elem: t.elem.map(&mut to), ..*t })?);
		}
		for t in &m.mems[inst.mems.len()..] {
			inst.mems.push(self.add_memory(*t)?);
		}
		for t in &m.tags[inst.tags.len()..] {
			let ty = to(*t);
			let obj = bulk::holds(self.c.types.comp(ty));
			let obj = self.c.types.hidden(obj);
			inst.tags.push(self.c.tags.len() as u32);
			self.c.tags.push(Tag { ty, obj });
		}
		self.c.gslots.resize(self.c.gslots.len() + m.gslots as usize, 0);
		for (g, s) in m.globals[m.nglobals..].iter().zip(&m.gslot) {
			let slot = inst.gbase + s;
			inst.globals.push(self.c.globals.len() as u32);
			inst.gslot.push(slot);
			self.c.globals.push(GlobalInst { slot, ty: GlobalType { ty: g.ty.map(&mut to), mutable: g.mutable } });
		}
		let (gbase, tables, mems) = (inst.gbase, inst.tables.clone(), inst.mems.clone());
		self.c.add_inst(inst);

		for ((i, s), g) in m.ginit.iter().zip(&m.gslot).zip(&m.globals[m.nglobals..]) {
			let w = g.ty.width() as usize;
			let v = self.init(me, *i, w)?;
			self.c.gslots[(gbase + s) as usize..][..w].copy_from_slice(&v[..w]);
		}
		for (i, t) in m.tinit.iter().zip(&tables[tables.len() - m.tinit.len()..]) {
			if let Some(i) = i {
				let v = self.init(me, *i, 1)?[0] as u32;
				self.c.tables[*t as usize].items.fill(v);
			}
		}
		for (n, e) in m.elems.iter().enumerate() {
			if let Mode::Declared = e.mode {
				continue;
			}
			for i in &e.items {
				let v = self.init(me, *i, 1)?[0] as u32;
				self.c.insts[me as usize].elems[n].push(v);
			}
		}
		for (n, e) in m.elems.iter().enumerate() {
			if let Mode::Active(t, at) = e.mode {
				let at = self.init(me, at, 1)?[0];
				let items = ::core::mem::take(&mut self.c.insts[me as usize].elems[n]);
				let t = &mut self.c.tables[tables[t as usize] as usize].items;
				let end = at.checked_add(items.len() as u64).filter(|e| *e <= t.len() as u64).ok_or(Trap::Table)?;
				t[at as usize..end as usize].copy_from_slice(&items);
			}
		}
		for (n, d) in m.datas.iter().enumerate() {
			if let Mode::Active(i, at) = d.mode {
				let at = self.init(me, at, 1)?[0];
				let b = self.c.mems[mems[i as usize] as usize].data();
				let end = at.checked_add(d.bytes.len() as u64).filter(|e| *e <= b.len() as u64).ok_or(Trap::Memory)?;
				b[at as usize..end as usize].copy_from_slice(&d.bytes);
				self.c.insts[me as usize].datas[n] = true;
			}
		}
		if let Some(f) = m.start {
			let f = self.c.insts[me as usize].funcs[f as usize];
			self.invoke(f, &[], 0)?;
		}
		Ok(Instance(me))
	}
}

// What a store has, by number. Only right with the store it's from

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Instance(u32);
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Func(u32);
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Memory(u32);
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Table(u32);
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Global(u32);
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct TagRef(u32);

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Extern {
	Func(Func),
	Memory(Memory),
	Table(Table),
	Global(Global),
	Tag(TagRef),
}

impl Extern {
	pub fn into_memory(self) -> Option<Memory> {
		if let Extern::Memory(m) = self { Some(m) } else { None }
	}
	pub fn into_func(self) -> Option<Func> {
		if let Extern::Func(f) = self { Some(f) } else { None }
	}
}

impl Instance {
	pub fn new(mut s: impl AsContextMut, m: &Module, imports: &[Extern]) -> Result<Instance> {
		s.as_context_mut().instantiate(m, imports)
	}
	fn at(self, i: &Inst, k: Kind, n: u32) -> Extern {
		let n = n as usize;
		match k {
			Kind::Func => Extern::Func(Func(i.funcs[n])),
			Kind::Table => Extern::Table(Table(i.tables[n])),
			Kind::Memory => Extern::Memory(Memory(i.mems[n])),
			Kind::Global => Extern::Global(Global(i.globals[n])),
			Kind::Tag => Extern::Tag(TagRef(i.tags[n])),
		}
	}
	pub fn exports(self, s: impl AsContext) -> impl Iterator<Item = Extern> {
		let i = &s.as_context().c.insts[self.0 as usize];
		i.m.exports.iter().map(|(_, k, n)| self.at(i, *k, *n)).collect::<Vec<_>>().into_iter()
	}
	pub fn get_export(self, s: impl AsContext, name: &str) -> Option<Extern> {
		let i = &s.as_context().c.insts[self.0 as usize];
		let (_, k, n) = &i.m.exports[*i.m.by_name.get(name)?];
		Some(self.at(i, *k, *n))
	}
	pub fn get_memory(self, s: impl AsContext, name: &str) -> Option<Memory> {
		self.get_export(s, name)?.into_memory()
	}
	pub fn get_func(self, s: impl AsContext, name: &str) -> Option<Func> {
		self.get_export(s, name)?.into_func()
	}
}

impl Memory {
	pub fn new(mut s: impl AsContextMut, min: u32, max: Option<u32>) -> Result<Memory> {
		s.as_context_mut().add_memory(MemType { wide: false, min: min as u64, max: max.map(|m| m as u64) }).map(Memory)
	}
	pub fn data_size(self, s: impl AsContext) -> usize {
		s.as_context().c.mems[self.0 as usize].len
	}
	pub fn data_and_store_mut<C: AsContextMut>(self, s: &mut C) -> (&mut [u8], &mut C::Data) {
		let s = s.as_context_mut();
		(s.c.mems[self.0 as usize].data(), &mut s.data)
	}
	pub fn read(self, s: impl AsContext, at: usize, to: &mut [u8]) -> Result<(), Trap> {
		let m = &s.as_context().c.mems[self.0 as usize];
		if at.checked_add(to.len()).is_none_or(|e| e > m.len) {
			return Err(Trap::Memory);
		}
		// SAFETY: it's in bounds
		unsafe { to.copy_from_slice(::core::slice::from_raw_parts(m.ptr.add(at), to.len())) };
		Ok(())
	}
	pub fn write(self, mut s: impl AsContextMut, at: usize, b: &[u8]) -> Result<(), Trap> {
		let m = s.as_context_mut().c.mems[self.0 as usize].data();
		let end = at.checked_add(b.len()).ok_or(Trap::Memory)?;
		m.get_mut(at..end).ok_or(Trap::Memory)?.copy_from_slice(b);
		Ok(())
	}
	pub fn grow(self, mut s: impl AsContextMut, pages: u64) -> Result<u64> {
		match s.as_context_mut().grow_memory(self.0, pages)? {
			Some(n) => Ok(n),
			None => bail!("failed to grow memory by {pages}"),
		}
	}
}

impl Table {
	pub fn new(mut s: impl AsContextMut, elem: ValType, wide: bool, min: u32, max: Option<u32>) -> Result<Table> {
		s.as_context_mut().add_table(TableType { elem, wide, min: min as u64, max: max.map(|m| m as u64) }).map(Table)
	}
}

impl Global {
	// One that doesn't change, unless it's said to. v is its bits
	pub fn new(mut s: impl AsContextMut, ty: ValType, mutable: bool, v: u64) -> Global {
		let c = &mut s.as_context_mut().c;
		c.globals.push(GlobalInst { slot: c.gslots.len() as u32, ty: GlobalType { ty, mutable } });
		c.gslots.extend([v, 0]);
		Global(c.globals.len() as u32 - 1)
	}
	pub fn get(self, s: impl AsContext) -> (ValType, [u64; 2]) {
		let c = &s.as_context().c;
		let g = c.globals[self.0 as usize];
		let at = g.slot as usize;
		(g.ty.ty, [c.gslots[at], c.gslots.get(at + 1).copied().unwrap_or(0)])
	}
}

impl Func {
	// f as the func that import i of m asks for
	pub fn fit(self, mut s: impl AsContextMut, m: &Module, i: usize) -> Func {
		let s = s.as_context_mut();
		let Import::Func(t) = m.0.imports[i].2 else { return self };
		let t = s.merge(m)[t as usize];
		s.retype(self, t)
	}
	// The same with the type of another
	pub fn like(self, mut s: impl AsContextMut, f: Func) -> Func {
		let s = s.as_context_mut();
		let t = s.c.funcs[f.0 as usize].ty;
		s.retype(self, t)
	}
	pub fn ty(self, s: impl AsContext) -> (Vec<ValType>, Vec<ValType>) {
		let c = &s.as_context().c;
		let f = c.types.func(c.funcs[self.0 as usize].ty).unwrap();
		(f.params.clone(), f.results.clone())
	}
	// Calls it with the bits of its args. Those of 16 bytes are two
	pub fn call(self, mut s: impl AsContextMut, args: &[u64]) -> Result<Vec<u64>> {
		let s = s.as_context_mut();
		let f = s.c.types.func(s.c.funcs[self.0 as usize].ty).unwrap();
		if types::width(&f.params) as usize != args.len() {
			bail!("wrong number of args");
		}
		let n = types::width(&f.results) as usize;
		s.invoke(self.0, args, n)
	}
}

// Refs, as the bits a call takes & gives. For tests
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Ref {
	Null,
	Func,
	I31(u32),
	Struct,
	Array,
	Exn,
	Host(u64),
}

impl<T: 'static> Store<T> {
	pub fn host_ref(&mut self, v: u64) -> Result<u64> {
		let r = loop {
			match self.0.c.heap.alloc(16, HOST, 0) {
				Some(r) => break r,
				None => self.0.room(16)?,
			}
		};
		// SAFETY: it has 8 bytes after its header
		unsafe { *(self.0.c.heap.at(r).add(8) as *mut u64) = v };
		Ok(r as u64)
	}
	pub fn look(&self, ty: ValType, r: u64) -> Ref {
		let c = &self.0.c;
		let r = r as u32;
		match ty {
			_ if r == 0 => Ref::Null,
			ValType::Ref(_, h) if c.types.top(h) == Heap::Func => Ref::Func,
			ValType::Ref(_, h) if c.types.top(h) == Heap::Exn => Ref::Exn,
			_ if r & 1 != 0 => Ref::I31(r >> 1),
			_ if c.heap.ty(r) == HOST => Ref::Host(unsafe { *(c.heap.at(r).add(8) as *const u64) }),
			_ if matches!(c.types.comp(c.heap.ty(r)), Comp::Array(_)) => Ref::Array,
			_ => Ref::Struct,
		}
	}
}

// The host's funcs

pub trait Arg: Sized + 'static {
	const TYPE: ValType;
	fn from(v: u64) -> Self;
	fn to(self) -> u64;
}
macro_rules! arg {
	($($t:ty, $v:expr, $from:expr, $to:expr;)*) => {
		$(impl Arg for $t {
			const TYPE: ValType = $v;
			fn from(v: u64) -> $t {
				$from(v)
			}
			fn to(self) -> u64 {
				$to(self)
			}
		})*
	};
}
arg! {
	i32, ValType::I32, |v| v as i32, |v| v as u32 as u64;
	i64, ValType::I64, |v| v as i64, |v| v as u64;
	f32, ValType::F32, |v| f32::from_bits(v as u32), |v: f32| v.to_bits() as u64;
	f64, ValType::F64, f64::from_bits, f64::to_bits;
	Option<Func>, ValType::Ref(true, Heap::Func), |v| (v as u32).checked_sub(1).map(Func), |v: Option<Func>| v.map_or(0, |f| f.0 as u64 + 1);
}

pub trait Ret {
	fn types() -> Vec<ValType>;
	fn put(self, to: &mut [u64]) -> Result<()>;
}
impl Ret for () {
	fn types() -> Vec<ValType> {
		Vec::new()
	}
	fn put(self, _: &mut [u64]) -> Result<()> {
		Ok(())
	}
}
impl<A: Arg> Ret for A {
	fn types() -> Vec<ValType> {
		vec![A::TYPE]
	}
	fn put(self, to: &mut [u64]) -> Result<()> {
		to[0] = self.to();
		Ok(())
	}
}
impl<R: Ret> Ret for Result<R> {
	fn types() -> Vec<ValType> {
		R::types()
	}
	fn put(self, to: &mut [u64]) -> Result<()> {
		self?.put(to)
	}
}

// M only tells apart funcs that take a Caller first & those that don't
pub trait IntoFunc<T, M>: Send + Sync + 'static {
	fn params() -> Vec<ValType>;
	fn results() -> Vec<ValType>;
	fn host(self) -> HostFn<T>;
}
pub struct With<A>(A);
pub struct Without<A>(A);
macro_rules! into_func {
	($($a:ident)*) => {
		#[allow(non_snake_case, unused)]
		impl<T: 'static, F, R: Ret, $($a: Arg),*> IntoFunc<T, With<($($a,)*)>> for F
		where
			F: Fn(Caller<'_, T>, $($a),*) -> R + Send + Sync + 'static,
		{
			fn params() -> Vec<ValType> {
				vec![$($a::TYPE),*]
			}
			fn results() -> Vec<ValType> {
				R::types()
			}
			fn host(self) -> HostFn<T> {
				Arc::new(move |c, v| {
					let mut i = v.iter();
					$(let $a = <$a as Arg>::from(*i.next().unwrap());)*
					self(c, $($a),*).put(v)
				})
			}
		}
		#[allow(non_snake_case, unused)]
		impl<T: 'static, F, R: Ret, $($a: Arg),*> IntoFunc<T, Without<($($a,)*)>> for F
		where
			F: Fn($($a),*) -> R + Send + Sync + 'static,
		{
			fn params() -> Vec<ValType> {
				vec![$($a::TYPE),*]
			}
			fn results() -> Vec<ValType> {
				R::types()
			}
			fn host(self) -> HostFn<T> {
				Arc::new(move |_, v| {
					let mut i = v.iter();
					$(let $a = <$a as Arg>::from(*i.next().unwrap());)*
					self($($a),*).put(v)
				})
			}
		}
	};
}
into_func!();
into_func!(A);
into_func!(A B);
into_func!(A B C);
into_func!(A B C D);
into_func!(A B C D E);
into_func!(A B C D E G);
into_func!(A B C D E G H);
into_func!(A B C D E G H I);
into_func!(A B C D E G H I J);

type Def<T> = (Vec<ValType>, Vec<ValType>, HostFn<T>);

// Funcs of the host's by module & name, for any number of stores
pub struct Linker<T>(BTreeMap<String, BTreeMap<String, Def<T>>>);

impl<T: 'static> Linker<T> {
	pub fn new(_: &Engine) -> Linker<T> {
		Linker(BTreeMap::new())
	}
	pub fn func_wrap<M, F: IntoFunc<T, M>>(&mut self, module: &str, name: &str, f: F) -> Result<&mut Self> {
		let d = (F::params(), F::results(), f.host());
		if self.0.entry(module.into()).or_default().insert(name.into(), d).is_some() {
			bail!("{module}.{name} is defined twice");
		}
		Ok(self)
	}
	pub fn get(&self, mut s: impl AsContextMut<Data = T>, module: &str, name: &str) -> Result<Extern> {
		let Some((p, r, f)) = self.0.get(module).and_then(|m| m.get(name)) else { bail!("no {module}.{name}") };
		let s = s.as_context_mut();
		let ty = s.func_type(p.clone(), r.clone());
		Ok(Extern::Func(s.add_host(ty, f.clone())))
	}
}
