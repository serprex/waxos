// Reads a module: checks all of it, & compiles its code with compile.rs
use crate::code::{Handler, Op};
use crate::compile::Compiler;
use crate::core::TOP;
use crate::native::Native;
use crate::types::*;
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::string::{String, ToString};
use alloc::vec::Vec;
use alloc::{format, vec};

// What's wrong. Where it is gets added once, by parse
pub type Res<T> = Result<T, String>;

pub fn bad<T>(s: &str) -> Res<T> {
	Err(s.to_string())
}

pub struct Reader<'a> {
	pub b: &'a [u8],
	pub at: usize,
	pub end: usize,
}

impl<'a> Reader<'a> {
	pub fn done(&self) -> bool {
		self.at >= self.end
	}
	#[inline]
	pub fn u8(&mut self) -> Res<u8> {
		if self.at >= self.end {
			return bad("unexpected end");
		}
		self.at += 1;
		Ok(self.b[self.at - 1])
	}
	pub fn peek(&self) -> u8 {
		if self.at < self.end { self.b[self.at] } else { 0 }
	}
	fn leb(&mut self, bits: u32, signed: bool) -> Res<u64> {
		let (mut v, mut shift) = (0u64, 0);
		loop {
			let c = self.u8()?;
			let left = bits - shift;
			if left < 7 {
				// the last byte's spare bits have to be 0, or the same as the sign
				let top = (c & 0x7f) >> if signed { left - 1 } else { left };
				let all = 0x7f >> if signed { left - 1 } else { left };
				if c & 0x80 != 0 {
					return bad("integer representation too long");
				}
				if top != 0 && !(signed && top == all) {
					return bad("integer too large");
				}
			}
			v |= ((c & 0x7f) as u64) << shift;
			shift += 7;
			if c & 0x80 == 0 {
				if signed && shift < 64 && c & 0x40 != 0 {
					v |= !0 << shift;
				}
				return Ok(v);
			}
		}
	}
	#[inline]
	pub fn u32(&mut self) -> Res<u32> {
		if self.at < self.end && self.b[self.at] < 0x80 {
			self.at += 1;
			return Ok(self.b[self.at - 1] as u32);
		}
		self.leb(32, false).map(|v| v as u32)
	}
	pub fn u64(&mut self) -> Res<u64> {
		self.leb(64, false)
	}
	pub fn s32(&mut self) -> Res<i32> {
		self.leb(32, true).map(|v| v as i32)
	}
	pub fn s33(&mut self) -> Res<i64> {
		self.leb(33, true).map(|v| v as i64)
	}
	pub fn s64(&mut self) -> Res<i64> {
		self.leb(64, true).map(|v| v as i64)
	}
	pub fn bytes(&mut self, n: usize) -> Res<&'a [u8]> {
		if n > self.end - self.at {
			return bad("length out of bounds");
		}
		self.at += n;
		Ok(&self.b[self.at - n..self.at])
	}
	fn name(&mut self) -> Res<String> {
		let n = self.u32()? as usize;
		match core::str::from_utf8(self.bytes(n)?) {
			Ok(s) => Ok(s.to_string()),
			Err(_) => bad("malformed UTF-8 encoding"),
		}
	}
	// How many things follow. Each has a byte at least, so a bad count can't ask for much memory
	fn count(&mut self) -> Res<usize> {
		let n = self.u32()? as usize;
		if n > self.end - self.at { bad("length out of bounds") } else { Ok(n) }
	}
}

fn abstract_heap(c: u8) -> Option<Heap> {
	Some(match c {
		0x69 => Heap::Exn,
		0x6a => Heap::Array,
		0x6b => Heap::Struct,
		0x6c => Heap::I31,
		0x6d => Heap::Eq,
		0x6e => Heap::Any,
		0x6f => Heap::Extern,
		0x70 => Heap::Func,
		0x71 => Heap::None,
		0x72 => Heap::NoExtern,
		0x73 => Heap::NoFunc,
		0x74 => Heap::NoExn,
		_ => return None,
	})
}

#[derive(Clone, Copy, Debug)]
pub struct TableType {
	pub elem: ValType,
	pub wide: bool,
	pub min: u64,
	pub max: Option<u64>,
}

#[derive(Clone, Copy, Debug)]
pub struct MemType {
	pub wide: bool,
	pub min: u64,
	pub max: Option<u64>,
}

#[derive(Clone, Copy, Debug)]
pub struct GlobalType {
	pub ty: ValType,
	pub mutable: bool,
}

#[derive(Clone, Copy, Debug)]
pub enum Import {
	// this one & a tag have a type's number in the registry
	Func(u32),
	Table(TableType),
	Memory(MemType),
	Global(GlobalType),
	Tag(u32),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
	Func,
	Table,
	Memory,
	Global,
	Tag,
}

// A value worked out when an instance is made: known already, a func, or code to run
#[derive(Clone, Copy, Debug)]
pub enum Init {
	Val(u64),
	Func(u32),
	Code(u32),
}

pub enum Mode {
	Passive,
	Active(u32, Init),
	Declared,
}

pub struct Elem {
	pub ty: ValType,
	pub items: Vec<Init>,
	pub mode: Mode,
}

pub struct Data {
	pub bytes: Vec<u8>,
	pub mode: Mode,
}

#[derive(Clone, Copy)]
pub struct Body {
	// where its code is, from & to
	pub start: u32,
	pub end: u32,
	// where a call of it goes: start, or compiled code
	pub place: u32,
}

pub struct Mod {
	pub types: Registry,
	// type index to its number in types
	pub tids: Vec<u32>,
	pub imports: Vec<(String, String, Import)>,
	// types of all, those imported first
	pub funcs: Vec<u32>,
	pub tables: Vec<TableType>,
	pub mems: Vec<MemType>,
	pub globals: Vec<GlobalType>,
	pub tags: Vec<u32>,
	// how many of the funcs & globals are imported
	pub nfuncs: usize,
	pub nglobals: usize,
	pub tinit: Vec<Option<Init>>,
	pub ginit: Vec<Init>,
	// where each global of its own goes, in slots, & how many slots that is
	pub gslot: Vec<u32>,
	pub gslots: u32,
	// for globals that never change & are known now
	pub gconst: Vec<Option<u64>>,
	pub exports: Vec<(String, Kind, u32)>,
	pub by_name: BTreeMap<String, usize>,
	pub start: Option<u32>,
	pub elems: Vec<Elem>,
	pub datas: Vec<Data>,
	pub ndatas: Option<u32>,
	// funcs ref.func can be used on
	pub refs: BTreeSet<u32>,
	pub code: Vec<u64>,
	pub bodies: Vec<Body>,
	pub handlers: Vec<Handler>,
	pub names: BTreeMap<u32, String>,
	pub native: Option<Native>,
}

impl Mod {
	pub fn heap(&self, r: &mut Reader) -> Res<Heap> {
		let v = r.s33()?;
		if v >= 0 {
			return self.tid(v as u32).map(Heap::Type);
		}
		if v < -64 { None } else { abstract_heap((v & 0x7f) as u8) }.ok_or_else(|| "malformed heap type".to_string())
	}
	pub fn tid(&self, i: u32) -> Res<u32> {
		self.tids.get(i as usize).copied().ok_or_else(|| format!("unknown type {i}"))
	}
	pub fn valtype(&self, r: &mut Reader) -> Res<ValType> {
		self.val(r, &mut |i| self.tid(i).map(Heap::Type))
	}
	fn val(&self, r: &mut Reader, f: &mut dyn FnMut(u32) -> Res<Heap>) -> Res<ValType> {
		Ok(match r.u8()? {
			0x7f => ValType::I32,
			0x7e => ValType::I64,
			0x7d => ValType::F32,
			0x7c => ValType::F64,
			0x7b => ValType::V128,
			c @ (0x63 | 0x64) => {
				let v = r.s33()?;
				let h = if v >= 0 {
					f(v as u32)?
				} else if let Some(h) = abstract_heap((v & 0x7f) as u8).filter(|_| v >= -64) {
					h
				} else {
					return bad("malformed heap type");
				};
				ValType::Ref(c == 0x63, h)
			}
			c => match abstract_heap(c) {
				Some(h) => ValType::Ref(true, h),
				None => return bad("malformed value type"),
			},
		})
	}
	fn reftype(&self, r: &mut Reader) -> Res<ValType> {
		match self.valtype(r)? {
			t if t.is_ref() => Ok(t),
			_ => bad("malformed reference type"),
		}
	}

	fn subtype(&self, r: &mut Reader, f: &mut dyn FnMut(u32) -> Res<Heap>, me: u32) -> Res<SubType> {
		let c = r.peek();
		let (mut last, mut sup) = (true, None);
		if c == 0x50 || c == 0x4f {
			r.u8()?;
			last = c == 0x4f;
			match r.count()? {
				0 => {}
				1 => {
					let s = r.u32()?;
					// it has to come before
					if s >= me {
						return Err(format!("unknown type {s}"));
					}
					sup = Some(f(s)?);
				}
				_ => return bad("sub type can have at most one super type"),
			}
		}
		let mut field = |r: &mut Reader| -> Res<Field> {
			let ty = match r.peek() {
				0x78 => Storage::I8,
				0x77 => Storage::I16,
				_ => Storage::Val(self.val(r, f)?),
			};
			if !matches!(ty, Storage::Val(_)) {
				r.u8()?;
			}
			match r.u8()? {
				m @ (0 | 1) => Ok(Field { ty, mutable: m == 1 }),
				_ => bad("malformed mutability"),
			}
		};
		let comp = match r.u8()? {
			0x60 => {
				let n = r.count()?;
				let params = (0..n).map(|_| self.val(r, f)).collect::<Res<_>>()?;
				let n = r.count()?;
				Comp::Func(FuncType { params, results: (0..n).map(|_| self.val(r, f)).collect::<Res<_>>()? })
			}
			0x5f => {
				let n = r.count()?;
				if n > 10000 {
					return bad("too many fields");
				}
				Comp::Struct((0..n).map(|_| field(r)).collect::<Res<_>>()?)
			}
			0x5e => Comp::Array(field(r)?),
			_ => return bad("malformed type"),
		};
		let (sup, near) = match sup {
			Some(Heap::Rec(s)) => (Some(s), true),
			Some(Heap::Type(s)) => (Some(s), false),
			_ => (None, false),
		};
		Ok(SubType { last, sup, near, comp })
	}

	fn types(&mut self, r: &mut Reader) -> Res<()> {
		for _ in 0..r.count()? {
			let mut n = 1;
			if r.peek() == 0x4e {
				r.u8()?;
				n = r.count()?;
			}
			let from = self.tids.len() as u32;
			let mut g = Vec::new();
			for i in 0..n as u32 {
				let mut f = |t: u32| match self.tids.get(t as usize) {
					Some(t) => Ok(Heap::Type(*t)),
					None if t < from + n as u32 => Ok(Heap::Rec(t - from)),
					None => Err(format!("unknown type {t}")),
				};
				g.push(self.subtype(r, &mut f, from + i)?);
			}
			let at = self.types.add(g);
			for i in 0..n as u32 {
				self.tids.push(at + i);
				if !self.types.sup_ok(at + i) {
					return Err(format!("sub type {} does not match super type", from + i));
				}
			}
		}
		Ok(())
	}

	fn limits(&self, r: &mut Reader) -> Res<(bool, u64, Option<u64>)> {
		let f = r.u8()?;
		if f & 2 != 0 && f < 8 {
			return bad("threads are not supported");
		}
		if f & !5 != 0 {
			return bad("malformed limits flags");
		}
		let wide = f & 4 != 0;
		let mut n = || if wide { r.u64() } else { r.u32().map(|v| v as u64) };
		let min = n()?;
		let max = if f & 1 != 0 { Some(n()?) } else { None };
		if max.is_some_and(|m| m < min) {
			return bad("size minimum must not be greater than maximum");
		}
		Ok((wide, min, max))
	}
	fn table(&self, r: &mut Reader) -> Res<TableType> {
		let elem = self.reftype(r)?;
		let (wide, min, max) = self.limits(r)?;
		Ok(TableType { elem, wide, min, max })
	}
	fn memory(&self, r: &mut Reader) -> Res<MemType> {
		let (wide, min, max) = self.limits(r)?;
		let most = if wide { 1 << 48 } else { 1 << 16 };
		if min > most || max.is_some_and(|m| m > most) {
			return bad("memory size must be at most 65536 pages (4GiB)");
		}
		Ok(MemType { wide, min, max })
	}
	fn global(&self, r: &mut Reader) -> Res<GlobalType> {
		let ty = self.valtype(r)?;
		match r.u8()? {
			m @ (0 | 1) => Ok(GlobalType { ty, mutable: m == 1 }),
			_ => bad("malformed mutability"),
		}
	}
	fn tag(&self, r: &mut Reader) -> Res<u32> {
		if r.u8()? != 0 {
			return bad("malformed tag attribute");
		}
		let t = r.u32()?;
		let t = self.tid(t)?;
		match self.types.func(t) {
			Some(f) if f.results.is_empty() => Ok(t),
			Some(_) => bad("non-empty tag result type"),
			None => bad("tag type is not a function type"),
		}
	}
	fn functype(&self, r: &mut Reader) -> Res<u32> {
		let i = r.u32()?;
		let t = self.tid(i)?;
		if self.types.func(t).is_some() { Ok(t) } else { Err(format!("type {i} is not a function type")) }
	}

	// A constant expression that gives a ty
	fn init(&mut self, r: &mut Reader, ty: ValType) -> Res<Init> {
		Compiler::constant(self, r, ty)
	}

	fn elem(&mut self, r: &mut Reader) -> Res<()> {
		let f = r.u32()?;
		if f > 7 {
			return bad("malformed elements segment kind");
		}
		let mut table = 0;
		if f & 1 == 0 && f & 2 != 0 {
			table = r.u32()?;
		}
		let mode = if f & 1 == 0 {
			let Some(t) = self.tables.get(table as usize) else { return Err(format!("unknown table {table}")) };
			let t = if t.wide { ValType::I64 } else { ValType::I32 };
			Mode::Active(table, self.init(r, t)?)
		} else if f & 2 != 0 {
			Mode::Declared
		} else {
			Mode::Passive
		};
		let ty = if f & 3 == 0 {
			ValType::Ref(f & 4 != 0, Heap::Func)
		} else if f & 4 != 0 {
			self.reftype(r)?
		} else if r.u8()? != 0 {
			return bad("malformed element kind");
		} else {
			ValType::Ref(false, Heap::Func)
		};
		if f & 1 == 0 && !self.types.sub(ty, self.tables[table as usize].elem) {
			return bad("type mismatch: element segment & table");
		}
		let mut items = Vec::new();
		for _ in 0..r.count()? {
			items.push(if f & 4 != 0 {
				self.init(r, ty)?
			} else {
				let i = r.u32()?;
				if i as usize >= self.funcs.len() {
					return Err(format!("unknown function {i}"));
				}
				self.refs.insert(i);
				Init::Func(i)
			});
		}
		self.elems.push(Elem { ty, items, mode });
		Ok(())
	}

	fn data(&mut self, r: &mut Reader) -> Res<()> {
		let f = r.u32()?;
		if f > 2 {
			return bad("malformed data segment kind");
		}
		let mem = if f == 2 { r.u32()? } else { 0 };
		let mode = if f == 1 {
			Mode::Passive
		} else {
			let Some(m) = self.mems.get(mem as usize) else { return Err(format!("unknown memory {mem}")) };
			let t = if m.wide { ValType::I64 } else { ValType::I32 };
			Mode::Active(mem, self.init(r, t)?)
		};
		let n = r.u32()? as usize;
		self.datas.push(Data { bytes: r.bytes(n)?.to_vec(), mode });
		Ok(())
	}

	fn import(&mut self, r: &mut Reader) -> Res<()> {
		let (m, n) = (r.name()?, r.name()?);
		let i = match r.u8()? {
			0 => Import::Func(self.functype(r)?),
			1 => Import::Table(self.table(r)?),
			2 => Import::Memory(self.memory(r)?),
			3 => Import::Global(self.global(r)?),
			4 => Import::Tag(self.tag(r)?),
			_ => return bad("malformed import kind"),
		};
		match i {
			Import::Func(t) => self.funcs.push(t),
			Import::Table(t) => self.tables.push(t),
			Import::Memory(t) => self.mems.push(t),
			Import::Global(t) => {
				self.globals.push(t);
				self.gconst.push(None);
			}
			Import::Tag(t) => self.tags.push(t),
		}
		self.imports.push((m, n, i));
		Ok(())
	}

	fn names(&mut self, r: &mut Reader) -> Res<()> {
		while !r.done() {
			let id = r.u8()?;
			let n = r.u32()? as usize;
			let end = r.at + r.bytes(n)?.len();
			if id == 1 {
				let mut r = Reader { b: r.b, at: end - n, end };
				for _ in 0..r.count()? {
					let i = r.u32()?;
					let n = r.name()?;
					self.names.insert(i, n);
				}
			}
		}
		Ok(())
	}

	fn sections(&mut self, r: &mut Reader, place: &dyn Fn(usize, u32) -> u32) -> Res<()> {
		if r.bytes(8).ok() != Some(b"\0asm\x01\0\0\0") {
			return bad(if r.b.starts_with(b"\0asm") { "unknown binary version" } else { "magic header not detected" });
		}
		// the order sections come in, by id
		const ORDER: [u8; 14] = [0, 1, 2, 3, 4, 5, 7, 8, 9, 10, 12, 13, 11, 6];
		let mut last = 0;
		let mut bodies = 0;
		let mut calls = Vec::new();
		let mut seen = BTreeMap::new();
		while !r.done() {
			let id = r.u8()?;
			let n = r.u32()? as usize;
			let from = r.at;
			r.bytes(n)?;
			let mut s = Reader { b: r.b, at: from, end: r.at };
			let r2 = &mut s;
			if id == 0 {
				// what's wrong in a name section doesn't matter
				if r2.name()? == "name" {
					let _ = self.names(r2);
				}
				continue;
			}
			let Some(&o) = ORDER.get(id as usize) else { return bad("malformed section id") };
			if o <= last {
				return bad("unexpected content after last section");
			}
			last = o;
			let out = self.section(id, r2, &mut bodies, &mut calls, &mut seen);
			if out.is_err() || r2.at != r2.end {
				r.at = r2.at;
				return out.and(bad("section size mismatch"));
			}
		}
		if self.funcs.len() - self.nfuncs != bodies {
			return bad("function and code section have inconsistent lengths");
		}
		if self.ndatas.is_some_and(|n| n as usize != self.datas.len()) {
			return bad("data count and data section have inconsistent lengths");
		}
		self.by_name = seen;
		if self.code.len() >= TOP as usize {
			return bad("too much code");
		}
		for (i, b) in self.bodies.iter_mut().enumerate() {
			b.place = place(i, b.start);
		}
		let mut by = 0;
		for at in calls {
			while self.bodies[by].end as usize <= at {
				by += 1;
			}
			let w = self.code[at];
			let f = (w >> 32) as usize;
			let to = self.bodies[f];
			self.code[at] = if (self.bodies[by].place ^ to.place) & TOP == 0 {
				w & 0xffff_ffff | (to.start as u64) << 32
			} else {
				// one runs & the other doesn't, so it has to go through Core's funcs
				let op = if w as u16 == Op::Tail as u16 { Op::TailI } else { Op::CallI };
				w & 0xffff_0000 | op as u64 | ((f + self.nfuncs) as u64) << 32
			};
		}
		Ok(())
	}

	fn section(&mut self, id: u8, r: &mut Reader, bodies: &mut usize, calls: &mut Vec<usize>, seen: &mut BTreeMap<String, usize>) -> Res<()> {
		match id {
			1 => self.types(r)?,
			2 => {
				for _ in 0..r.count()? {
					self.import(r)?;
				}
				self.nfuncs = self.funcs.len();
				self.nglobals = self.globals.len();
			}
			3 => {
				for _ in 0..r.count()? {
					let t = self.functype(r)?;
					self.funcs.push(t);
				}
			}
			4 => {
				for _ in 0..r.count()? {
					let full = r.peek() == 0x40;
					if full && (r.u8()?, r.u8()?) != (0x40, 0) {
						return bad("malformed table");
					}
					let t = self.table(r)?;
					if !full && !t.elem.defaults() {
						return bad("type mismatch: table needs an initializer");
					}
					let i = if full { Some(self.init(r, t.elem)?) } else { None };
					self.tables.push(t);
					self.tinit.push(i);
				}
			}
			5 => {
				for _ in 0..r.count()? {
					let m = self.memory(r)?;
					self.mems.push(m);
				}
			}
			13 => {
				for _ in 0..r.count()? {
					let t = self.tag(r)?;
					self.tags.push(t);
				}
			}
			6 => {
				for _ in 0..r.count()? {
					let g = self.global(r)?;
					let i = self.init(r, g.ty)?;
					self.gconst.push(match i {
						Init::Val(v) if !g.mutable && g.ty != ValType::V128 => Some(v),
						_ => None,
					});
					self.globals.push(g);
					self.ginit.push(i);
					self.gslot.push(self.gslots);
					self.gslots += g.ty.width();
				}
			}
			7 => {
				for _ in 0..r.count()? {
					let n = r.name()?;
					let k = r.u8()?;
					let i = r.u32()?;
					let (k, len, what) = match k {
						0 => (Kind::Func, self.funcs.len(), "function"),
						1 => (Kind::Table, self.tables.len(), "table"),
						2 => (Kind::Memory, self.mems.len(), "memory"),
						3 => (Kind::Global, self.globals.len(), "global"),
						4 => (Kind::Tag, self.tags.len(), "tag"),
						_ => return bad("malformed export kind"),
					};
					if i as usize >= len {
						return Err(format!("unknown {what} {i}"));
					}
					if seen.insert(n.clone(), self.exports.len()).is_some() {
						return Err(format!("duplicate export name {n}"));
					}
					if k == Kind::Func {
						self.refs.insert(i);
					}
					self.exports.push((n, k, i));
				}
			}
			8 => {
				let f = r.u32()?;
				match self.funcs.get(f as usize).map(|t| self.types.func(*t).unwrap()) {
					None => return Err(format!("unknown function {f}")),
					Some(t) if t.params.is_empty() && t.results.is_empty() => {}
					_ => return bad("start function"),
				}
				self.start = Some(f);
			}
			9 => {
				for _ in 0..r.count()? {
					self.elem(r)?;
				}
			}
			12 => self.ndatas = Some(r.u32()?),
			10 => {
				*bodies = r.count()?;
				if self.funcs.len() - self.nfuncs != *bodies {
					return bad("function and code section have inconsistent lengths");
				}
				for i in 0..*bodies {
					let n = r.u32()? as usize;
					let at = r.at;
					r.bytes(n)?;
					let mut s = Reader { b: r.b, at, end: at + n };
					let start = self.code.len() as u32;
					if let Err(e) = Compiler::body(self, &mut s, self.funcs[self.nfuncs + i], calls) {
						r.at = s.at;
						return Err(e);
					}
					self.bodies.push(Body { start, end: self.code.len() as u32, place: start });
				}
			}
			_ => {
				for _ in 0..r.count()? {
					self.data(r)?;
				}
			}
		}
		Ok(())
	}
}

impl Mod {
	pub fn new() -> Mod {
		Mod {
			types: Registry::new(),
			tids: Vec::new(),
			imports: Vec::new(),
			funcs: Vec::new(),
			tables: Vec::new(),
			mems: Vec::new(),
			globals: Vec::new(),
			tags: Vec::new(),
			nfuncs: 0,
			nglobals: 0,
			tinit: Vec::new(),
			ginit: Vec::new(),
			gslot: Vec::new(),
			gslots: 0,
			gconst: Vec::new(),
			exports: Vec::new(),
			by_name: BTreeMap::new(),
			start: None,
			elems: Vec::new(),
			datas: Vec::new(),
			ndatas: None,
			refs: BTreeSet::new(),
			// nothing starts at 0
			code: vec![0],
			bodies: Vec::new(),
			handlers: Vec::new(),
			names: BTreeMap::new(),
			native: None,
		}
	}
}

// place gives each func's place, from its number & where its code for the interpreter starts
pub fn parse(b: &[u8], place: &dyn Fn(usize, u32) -> u32) -> Res<Mod> {
	let mut m = Mod::new();
	let mut r = Reader { b, at: 0, end: b.len() };
	match m.sections(&mut r, place) {
		Ok(()) => Ok(m),
		Err(e) => Err(format!("{e} (at offset 0x{:x})", r.at)),
	}
}
