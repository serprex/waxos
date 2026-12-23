// Wasm's types. A Registry holds rec groups, each once however often it's declared, so two types are the same
// when their numbers are. A module has one of its own, & a store one for all its instances
use alloc::collections::BTreeMap;
use alloc::vec::Vec;

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Heap {
	Any,
	Eq,
	I31,
	Struct,
	Array,
	None,
	Func,
	NoFunc,
	Extern,
	NoExtern,
	Exn,
	NoExn,
	// a type's number in the registry
	Type(u32),
	// one in the same rec group, only in a registry's keys
	Rec(u32),
	// what unreachable code has
	Bot,
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum ValType {
	I32,
	I64,
	F32,
	F64,
	V128,
	// whether it can be null
	Ref(bool, Heap),
	Bot,
}

impl ValType {
	// how many slots it takes
	pub fn width(self) -> u32 {
		if self == ValType::V128 { 2 } else { 1 }
	}
	pub fn is_ref(self) -> bool {
		matches!(self, ValType::Ref(..) | ValType::Bot)
	}
	pub fn defaults(self) -> bool {
		!matches!(self, ValType::Ref(false, _))
	}
	pub fn map(self, f: &mut impl FnMut(u32) -> u32) -> ValType {
		match self {
			ValType::Ref(n, Heap::Type(t)) => ValType::Ref(n, Heap::Type(f(t))),
			t => t,
		}
	}
}

pub fn width(t: &[ValType]) -> u32 {
	t.iter().map(|t| t.width()).sum()
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Storage {
	I8,
	I16,
	Val(ValType),
}

impl Storage {
	pub fn unpack(self) -> ValType {
		match self {
			Storage::Val(t) => t,
			_ => ValType::I32,
		}
	}
	// log2 of its size in the heap
	pub fn log(self) -> u32 {
		match self {
			Storage::I8 => 0,
			Storage::I16 => 1,
			Storage::Val(ValType::I64 | ValType::F64) => 3,
			Storage::Val(ValType::V128) => 4,
			_ => 2,
		}
	}
	// whether the GC looks at it. Funcs aren't in the heap
	pub fn traced(self, r: &Registry) -> bool {
		match self {
			Storage::Val(ValType::Ref(_, h)) => !r.sub_heap(h, Heap::Func),
			_ => false,
		}
	}
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub struct Field {
	pub ty: Storage,
	pub mutable: bool,
}

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord, Debug, Default)]
pub struct FuncType {
	pub params: Vec<ValType>,
	pub results: Vec<ValType>,
}

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Comp {
	Func(FuncType),
	Struct(Vec<Field>),
	Array(Field),
}

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub struct SubType {
	pub last: bool,
	pub sup: Option<u32>,
	// whether sup is in the same group. Only in a registry's keys
	pub near: bool,
	pub comp: Comp,
}

impl SubType {
	fn map(&self, f: &mut impl FnMut(Heap) -> Heap) -> SubType {
		let mut v = |t: ValType| match t {
			ValType::Ref(n, h) => ValType::Ref(n, f(h)),
			t => t,
		};
		let mut fd = |x: &Field| Field { ty: if let Storage::Val(t) = x.ty { Storage::Val(v(t)) } else { x.ty }, mutable: x.mutable };
		let comp = match &self.comp {
			Comp::Struct(s) => Comp::Struct(s.iter().map(&mut fd).collect()),
			Comp::Array(a) => Comp::Array(fd(a)),
			Comp::Func(t) => {
				Comp::Func(FuncType { params: t.params.iter().map(|t| v(*t)).collect(), results: t.results.iter().map(|t| v(*t)).collect() })
			}
		};
		let (sup, near) = match self.sup.map(|s| f(if self.near { Heap::Rec(s) } else { Heap::Type(s) })) {
			Some(Heap::Rec(s)) => (Some(s), true),
			Some(Heap::Type(s)) => (Some(s), false),
			_ => (None, false),
		};
		SubType { last: self.last, sup, near, comp }
	}
}

// A type & what's worked out from it
#[derive(Clone)]
pub struct Type {
	pub sub: SubType,
	// its supertypes from the topmost down, then itself
	pub supers: Vec<u32>,
	// a struct's field offsets from the object's start, & log2 of their sizes
	pub at: Vec<(u32, u32)>,
	// offsets of the fields the GC looks at
	pub refs: Vec<u32>,
	// a struct's size with its header, or log2 of an array's element size
	pub size: u32,
	// whether the GC looks at an array's elements
	pub traced: bool,
}

#[derive(Clone)]
pub struct Registry {
	pub types: Vec<Type>,
	// where each group starts & how long it is, in the order they came
	pub groups: Vec<(u32, u32)>,
	known: BTreeMap<Vec<SubType>, u32>,
}

// Types with a use of their own. 0 marks free room in the heap, so no object has it
pub const HOST: u32 = 1;

impl Default for Registry {
	fn default() -> Self {
		Self::new()
	}
}

impl Registry {
	pub fn new() -> Registry {
		let mut r = Registry { types: Vec::new(), groups: Vec::new(), known: BTreeMap::new() };
		r.hidden(Vec::new());
		r.hidden([Storage::Val(ValType::I64)].into());
		r
	}

	// A struct type no module can name: for exceptions, & refs the host made
	pub fn hidden(&mut self, f: Vec<Storage>) -> u32 {
		let f = f.into_iter().map(|ty| Field { ty, mutable: false }).collect();
		let n = self.types.len() as u32;
		self.push(SubType { last: true, sup: None, near: false, comp: Comp::Struct(f) });
		n
	}

	fn push(&mut self, sub: SubType) {
		self.types.push(Type { sub, supers: Vec::new(), at: Vec::new(), refs: Vec::new(), size: 0, traced: false });
		self.layout(self.types.len() - 1);
	}

	fn layout(&mut self, i: usize) {
		let t = &self.types[i];
		let mut supers = t.sub.sup.map_or(Vec::new(), |s| self.types[s as usize].supers.clone());
		supers.push(i as u32);
		let (mut at, mut refs, mut size, mut traced) = (Vec::new(), Vec::new(), 8u32, false);
		match &t.sub.comp {
			Comp::Struct(f) => {
				for f in f {
					let log = f.ty.log();
					let align = (1 << log.min(3)) - 1;
					size = (size + align) & !align;
					if f.ty.traced(self) {
						refs.push(size);
					}
					at.push((size, log));
					size += 1 << log;
				}
			}
			Comp::Array(f) => (size, traced) = (f.ty.log(), f.ty.traced(self)),
			Comp::Func(_) => {}
		}
		let t = &mut self.types[i];
		(t.supers, t.at, t.refs, t.size, t.traced) = (supers, at, refs, size, traced);
	}

	// Adds a group, in which Rec(i) is its own type i, giving the number of its first type
	pub fn add(&mut self, group: Vec<SubType>) -> u32 {
		if let Some(&n) = self.known.get(&group) {
			return n;
		}
		let n = self.types.len() as u32;
		let full: Vec<SubType> = group.iter().map(|t| t.map(&mut |h| if let Heap::Rec(i) = h { Heap::Type(n + i) } else { h })).collect();
		self.groups.push((n, group.len() as u32));
		self.known.insert(group, n);
		let from = self.types.len();
		for t in full {
			self.types.push(Type { sub: t, supers: Vec::new(), at: Vec::new(), refs: Vec::new(), size: 0, traced: false });
		}
		// once all are there, as a field may be of a later type
		for i in from..self.types.len() {
			self.layout(i);
		}
		n
	}

	// Adds all the types of another, giving where each one is here
	pub fn merge(&mut self, o: &Registry) -> Vec<u32> {
		let mut to: Vec<u32> = (0..o.types.len() as u32).collect();
		for &(start, n) in &o.groups {
			let g = (start..start + n)
				.map(|i| {
					o.types[i as usize].sub.map(&mut |h| match h {
						Heap::Type(t) if t >= start && t < start + n => Heap::Rec(t - start),
						Heap::Type(t) => Heap::Type(to[t as usize]),
						h => h,
					})
				})
				.collect();
			let at = self.add(g);
			for i in 0..n {
				to[(start + i) as usize] = at + i;
			}
		}
		to
	}

	pub fn comp(&self, t: u32) -> &Comp {
		&self.types[t as usize].sub.comp
	}

	pub fn func(&self, t: u32) -> Option<&FuncType> {
		match self.comp(t) {
			Comp::Func(f) => Some(f),
			_ => None,
		}
	}

	pub fn sub_type(&self, a: u32, b: u32) -> bool {
		a == b || {
			let (a, b) = (&self.types[a as usize].supers, &self.types[b as usize].supers);
			b.len() <= a.len() && a[b.len() - 1] == b[b.len() - 1]
		}
	}

	// The top of the hierarchy h is in
	pub fn top(&self, h: Heap) -> Heap {
		match h {
			Heap::Func | Heap::NoFunc => Heap::Func,
			Heap::Extern | Heap::NoExtern => Heap::Extern,
			Heap::Exn | Heap::NoExn => Heap::Exn,
			Heap::Type(t) if self.func(t).is_some() => Heap::Func,
			_ => Heap::Any,
		}
	}

	pub fn sub_heap(&self, a: Heap, b: Heap) -> bool {
		if a == b {
			return true;
		}
		match (a, b) {
			(Heap::Bot, _) => true,
			(_, Heap::Bot) => false,
			(Heap::Type(a), Heap::Type(b)) => self.sub_type(a, b),
			(Heap::None, _) => self.top(b) == Heap::Any,
			(Heap::NoFunc, _) => self.top(b) == Heap::Func,
			(Heap::NoExtern, _) => b == Heap::Extern,
			(Heap::NoExn, _) => b == Heap::Exn,
			(Heap::I31 | Heap::Struct | Heap::Array, _) => matches!(b, Heap::Eq | Heap::Any),
			(Heap::Eq, _) => b == Heap::Any,
			(Heap::Type(a), _) => match self.comp(a) {
				Comp::Func(_) => b == Heap::Func,
				Comp::Struct(_) => matches!(b, Heap::Struct | Heap::Eq | Heap::Any),
				Comp::Array(_) => matches!(b, Heap::Array | Heap::Eq | Heap::Any),
			},
			_ => false,
		}
	}

	pub fn sub(&self, a: ValType, b: ValType) -> bool {
		match (a, b) {
			(ValType::Bot, _) => true,
			(ValType::Ref(n, a), ValType::Ref(m, b)) => (m || !n) && self.sub_heap(a, b),
			_ => a == b,
		}
	}

	fn sub_field(&self, a: &Field, b: &Field) -> bool {
		let one = |a: Storage, b: Storage| match (a, b) {
			(Storage::Val(a), Storage::Val(b)) => self.sub(a, b),
			_ => a == b,
		};
		a.mutable == b.mutable && one(a.ty, b.ty) && (!a.mutable || one(b.ty, a.ty))
	}

	// Whether a type's declared supertype can be that
	pub fn sup_ok(&self, t: u32) -> bool {
		let s = &self.types[t as usize].sub;
		let Some(sup) = s.sup else { return true };
		let p = &self.types[sup as usize].sub;
		!p.last
			&& match (&s.comp, &p.comp) {
				(Comp::Func(a), Comp::Func(b)) => {
					a.params.len() == b.params.len()
						&& a.results.len() == b.results.len()
						&& a.params.iter().zip(&b.params).all(|(a, b)| self.sub(*b, *a))
						&& a.results.iter().zip(&b.results).all(|(a, b)| self.sub(*a, *b))
				}
				(Comp::Struct(a), Comp::Struct(b)) => a.len() >= b.len() && a.iter().zip(b).all(|(a, b)| self.sub_field(a, b)),
				(Comp::Array(a), Comp::Array(b)) => self.sub_field(a, b),
				_ => false,
			}
	}
}
