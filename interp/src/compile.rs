// Checks a function & compiles it to what run.rs runs, in one go.
// A value on the wasm stack that's only a local or a constant isn't copied to its slot until it has to be, so ops read
// locals straight from where they are, & =x writes them there
use crate::code::*;
use crate::module::*;
use crate::types::*;
use alloc::vec::Vec;
use alloc::{format, vec};

#[derive(Clone, Copy, PartialEq, Debug)]
enum Src {
	Slot,
	// a local's slot
	Local(u16),
	Const(u64),
}

#[derive(Clone, Copy, Debug)]
struct Ent {
	ty: ValType,
	src: Src,
	// where it goes when it's not left as src
	slot: u32,
}

// Something to change once it's known where a label is
#[derive(Clone, Copy)]
enum Patch {
	// the top half of this word
	Code(usize),
	// a catch of a handler
	Catch(usize, usize),
}

#[derive(Clone, Copy, PartialEq)]
enum Is {
	Block,
	Loop,
	If,
	Else,
	Try,
	Func,
}

#[derive(Clone, Copy)]
enum BlockType {
	Empty,
	One(ValType),
	Func(u32),
}

struct Ctl {
	is: Is,
	ty: BlockType,
	// how much was on the stack before its params
	height: usize,
	// the slot its params & results start at
	slot: u32,
	// nothing gets to where we are in it, so it makes no code
	dead: bool,
	// so because of a branch in it: then its stack has whatever is asked of it
	any: bool,
	patches: Vec<Patch>,
	// where a loop starts, or the branch to an if's else is
	at: usize,
	// how many locals had been set before it
	set: usize,
	catches: Vec<(Option<u32>, bool, u32)>,
}

pub struct Compiler<'a, 'b> {
	m: &'a mut Mod,
	r: &'a mut Reader<'b>,
	calls: &'a mut Vec<usize>,
	// a constant expression, not a function
	konst: bool,
	locals: Vec<ValType>,
	lslot: Vec<u32>,
	nlocals: u32,
	// locals of a type with no default that are set, in all & in order
	isset: Vec<bool>,
	set: Vec<u32>,
	stack: Vec<Ent>,
	// how many of the stack are Local
	lazy: usize,
	ctls: Vec<Ctl>,
	max: u32,
	// where the last op is, when it's one word, puts a result in a & no branch goes after it
	last: Option<usize>,
}

const I32: ValType = ValType::I32;
const I64: ValType = ValType::I64;
const F32: ValType = ValType::F32;
const F64: ValType = ValType::F64;
const V128: ValType = ValType::V128;

fn null(h: Heap) -> ValType {
	ValType::Ref(true, h)
}

// What the number ops from 0x45 on take & give
fn number(c: u8) -> (ValType, u32, ValType) {
	match c {
		0x45 => (I32, 1, I32),
		0x46..=0x4f => (I32, 2, I32),
		0x50 => (I64, 1, I32),
		0x51..=0x5a => (I64, 2, I32),
		0x5b..=0x60 => (F32, 2, I32),
		0x61..=0x66 => (F64, 2, I32),
		0x67..=0x69 | 0xc0 | 0xc1 => (I32, 1, I32),
		0x6a..=0x78 => (I32, 2, I32),
		0x79..=0x7b | 0xc2..=0xc4 => (I64, 1, I64),
		0x7c..=0x8a => (I64, 2, I64),
		0x8b..=0x91 => (F32, 1, F32),
		0x92..=0x98 => (F32, 2, F32),
		0x99..=0x9f => (F64, 1, F64),
		0xa0..=0xa6 => (F64, 2, F64),
		0xa7 => (I64, 1, I32),
		0xa8 | 0xa9 | 0xbc | 0xc5 | 0xc6 => (F32, 1, I32),
		0xaa | 0xab | 0xc7 | 0xc8 => (F64, 1, I32),
		0xac | 0xad => (I32, 1, I64),
		0xae | 0xaf | 0xc9 | 0xca => (F32, 1, I64),
		0xb0 | 0xb1 | 0xbd | 0xcb | 0xcc => (F64, 1, I64),
		0xb2 | 0xb3 | 0xbe => (I32, 1, F32),
		0xb4 | 0xb5 => (I64, 1, F32),
		0xb6 => (F64, 1, F32),
		0xb7 | 0xb8 => (I32, 1, F64),
		0xb9 | 0xba | 0xbf => (I64, 1, F64),
		_ => (F32, 1, F64),
	}
}

// How each vector op is used: 1 to 3 vectors that give one, t for one that gives an i32, s for one shifted by an i32
fn vector(c: u32) -> u8 {
	match c {
		77 | 94..=98 | 103..=106 | 116 | 117 | 122 | 124..=129 | 135..=138 | 148 | 160 | 161 | 167..=170 | 192 | 193 => b'1',
		199..=202 | 224 | 225 | 227 | 236 | 237 | 239 | 248..=255 | 0x101..=0x104 => b'1',
		14 | 35..=76 | 78..=81 | 101 | 102 | 110..=115 | 118..=121 | 123 | 130 | 133 | 134 | 142..=147 | 149..=153 => b'2',
		155..=159 | 174 | 177 | 181..=186 | 188..=191 | 206 | 209 | 213..=223 | 228..=235 | 240..=247 | 0x100 | 0x10d..=0x112 => b'2',
		82 | 0x105..=0x10c | 0x113 => b'3',
		83 | 99 | 100 | 131 | 132 | 163 | 164 | 195 | 196 => b't',
		107..=109 | 139..=141 | 171..=173 | 203..=205 => b's',
		_ => b' ',
	}
}

impl<'a, 'b> Compiler<'a, 'b> {
	fn new(m: &'a mut Mod, r: &'a mut Reader<'b>, calls: &'a mut Vec<usize>, t: u32) -> Compiler<'a, 'b> {
		let params = m.types.func(t).unwrap().params.clone();
		let mut c = Compiler {
			isset: vec![true; params.len()],
			locals: params,
			m,
			r,
			calls,
			konst: false,
			lslot: Vec::new(),
			nlocals: 0,
			set: Vec::new(),
			stack: Vec::new(),
			lazy: 0,
			ctls: Vec::new(),
			max: 0,
			last: None,
		};
		for t in &c.locals {
			c.lslot.push(c.nlocals);
			c.nlocals += t.width();
		}
		c
	}

	pub fn body(m: &'a mut Mod, r: &'a mut Reader<'b>, t: u32, calls: &'a mut Vec<usize>) -> Res<()> {
		let mut c = Compiler::new(m, r, calls, t);
		let params = c.nlocals;
		for _ in 0..c.r.u32()? {
			let n = c.r.u32()? as usize;
			let ty = c.m.valtype(c.r)?;
			if c.locals.len() + n > 50000 {
				return bad("too many locals");
			}
			for _ in 0..n {
				c.locals.push(ty);
				c.isset.push(ty.defaults());
				c.lslot.push(c.nlocals);
				c.nlocals += ty.width();
			}
		}
		c.func(params, BlockType::Func(t))
	}

	// A constant expression that gives a ty. It's compiled as a func, unless it's as simple as most are
	pub fn constant(m: &'a mut Mod, r: &'a mut Reader<'b>, ty: ValType) -> Res<Init> {
		let from = m.code.len();
		let at = r.at;
		let first = r.peek();
		let t = m.types.hidden(Vec::new());
		m.types.types[t as usize].sub.comp = Comp::Func(FuncType::default());
		let mut calls = Vec::new();
		let mut c = Compiler::new(m, r, &mut calls, t);
		c.konst = true;
		c.func(0, BlockType::One(ty))?;
		c.m.types.types.pop();
		// one op & its end
		let mut s = Reader { b: r.b, at: at + 1, end: r.end };
		let simple = match first {
			0x41 => Some(Init::Val(s.s32()? as u32 as u64)),
			0x42 => Some(Init::Val(s.s64()? as u64)),
			0xd0 => s.s33().ok().map(|_| Init::Val(0)),
			0xd2 => Some(Init::Func(s.u32()?)),
			_ => None,
		};
		if let Some(i) = simple.filter(|_| s.at + 1 == r.at) {
			m.code.truncate(from);
			return Ok(i);
		}
		Ok(Init::Code(from as u32))
	}

	fn func(&mut self, params: u32, ty: BlockType) -> Res<()> {
		let head = self.m.code.len();
		self.m.code.push(0);
		self.max = self.nlocals;
		self.enter(Is::Func, ty, 0)?;
		while !self.ctls.is_empty() {
			let c = self.r.u8()?;
			self.op(c)?;
		}
		if !self.r.done() && !self.konst {
			return bad("operators remaining after end of function");
		}
		// results can take more room than all else
		let (r, _) = (self.results(ty), 0);
		self.max = self.max.max(self.nlocals + width(&r));
		if self.max > 0xffff {
			return bad("function has too many locals or too deep a stack");
		}
		self.m.code[head] = word(Op::Enter, params as u16, self.nlocals as u16, self.max as u16);
		Ok(())
	}

	fn params(&self, t: BlockType) -> Vec<ValType> {
		match t {
			BlockType::Func(t) => self.m.types.func(t).unwrap().params.clone(),
			_ => Vec::new(),
		}
	}
	fn results(&self, t: BlockType) -> Vec<ValType> {
		match t {
			BlockType::Empty => Vec::new(),
			BlockType::One(t) => vec![t],
			BlockType::Func(t) => self.m.types.func(t).unwrap().results.clone(),
		}
	}

	// The stack

	fn dead(&self) -> bool {
		self.ctls.last().is_some_and(|c| c.dead)
	}
	fn next(&self) -> u32 {
		self.stack.last().map_or(self.nlocals, |e| e.slot + e.ty.width())
	}
	fn push_src(&mut self, ty: ValType, src: Src) {
		let slot = self.next();
		self.max = self.max.max(slot + ty.width());
		self.lazy += matches!(src, Src::Local(_)) as usize;
		self.stack.push(Ent { ty, src, slot });
	}
	fn push(&mut self, ty: ValType) {
		self.push_src(ty, Src::Slot);
	}
	fn push_all(&mut self, t: &[ValType]) {
		for t in t {
			self.push(*t);
		}
	}
	fn any(&mut self) -> Res<Ent> {
		let c = self.ctls.last().unwrap();
		if self.stack.len() == c.height {
			if c.any {
				return Ok(Ent { ty: ValType::Bot, src: Src::Slot, slot: self.next() });
			}
			return bad("type mismatch: nothing on the stack");
		}
		let e = self.stack.pop().unwrap();
		self.lazy -= matches!(e.src, Src::Local(_)) as usize;
		Ok(e)
	}
	fn expect(&self, got: ValType, want: ValType) -> Res<()> {
		if got == want || self.m.types.sub(got, want) { Ok(()) } else { Err(format!("type mismatch: expected {want:?}, found {got:?}")) }
	}
	fn pop(&mut self, want: ValType) -> Res<Ent> {
		let e = self.any()?;
		self.expect(e.ty, want)?;
		Ok(e)
	}
	fn pop_all(&mut self, t: &[ValType]) -> Res<()> {
		for t in t.iter().rev() {
			self.pop(*t)?;
		}
		Ok(())
	}
	fn pop_ref(&mut self) -> Res<(Ent, bool, Heap)> {
		let e = self.any()?;
		match e.ty {
			ValType::Ref(n, h) => Ok((e, n, h)),
			ValType::Bot => Ok((e, false, Heap::Bot)),
			t => Err(format!("type mismatch: expected a reference, found {t:?}")),
		}
	}
	// What a memory's or table's addresses are
	fn addr(wide: bool) -> ValType {
		if wide { I64 } else { I32 }
	}

	// Code

	fn emit(&mut self, w: u64) {
		self.last = None;
		if !self.dead() {
			self.m.code.push(w);
		}
	}
	fn emit2(&mut self, w: u64, x: u64) {
		self.emit(w);
		self.emit(x);
	}
	fn constant_at(&mut self, slot: u32, v: u64) {
		if v >> 32 == 0 {
			self.emit(word32(Op::Const32, slot as u16, v as u32));
		} else {
			self.emit2(word(Op::Const64, slot as u16, 0, 0), v);
		}
	}
	// The slot e is in. A constant is put in one first
	fn slot(&mut self, e: Ent) -> u16 {
		match e.src {
			Src::Slot => e.slot as u16,
			Src::Local(l) => l,
			Src::Const(v) => {
				self.constant_at(e.slot, v);
				e.slot as u16
			}
		}
	}
	// Has e in slot `to`
	fn put(&mut self, e: Ent, to: u32) {
		let from = match e.src {
			Src::Const(v) => return self.constant_at(to, v),
			Src::Slot => e.slot,
			Src::Local(l) => l as u32,
		};
		if from != to {
			let op = if e.ty == V128 { Op::Copy2 } else { Op::Copy };
			self.emit(word(op, to as u16, from as u16, 0));
		}
	}
	// Pushes the result of an op that takes one word
	fn result(&mut self, op: Op, b: u16, c: u16, ty: ValType) {
		let a = self.next() as u16;
		self.emit(word(op, a, b, c));
		if !self.dead() {
			self.last = Some(self.m.code.len() - 1);
		}
		self.push(ty);
	}
	// The same with more words
	fn result2(&mut self, op: Op, b: u16, c: u16, x: u64, ty: ValType) {
		let a = self.next() as u16;
		self.emit2(word(op, a, b, c), x);
		self.push(ty);
	}
	// Has the args from depth n up in their slots, giving the first one's. They're popped after
	fn args(&mut self, t: &[ValType]) -> Res<u16> {
		let c = self.ctls.last().unwrap();
		let from = self.stack.len().saturating_sub(t.len()).max(c.height);
		for i in from..self.stack.len() {
			let e = self.stack[i];
			if e.src != Src::Slot {
				self.put(e, e.slot);
			}
		}
		self.pop_all(t)?;
		Ok(self.next() as u16)
	}
	// Has all locals on the stack in their slots, & all of the top n, for code that can be got to in more than one way
	fn flush(&mut self, n: usize) {
		let top = self.stack.len().saturating_sub(n);
		let mut i = self.stack.len();
		while i > 0 && (i > top || self.lazy > 0) {
			i -= 1;
			let e = self.stack[i];
			let local = matches!(e.src, Src::Local(_));
			if local || i >= top && e.src != Src::Slot {
				self.put(e, e.slot);
				self.stack[i].src = Src::Slot;
				self.lazy -= local as usize;
			}
		}
	}
	// Local l is about to change: what's on the stack from it keeps its value
	fn keep(&mut self, l: u16) {
		let mut left = self.lazy;
		let mut i = self.stack.len();
		while left > 0 {
			i -= 1;
			let e = self.stack[i];
			left -= matches!(e.src, Src::Local(_)) as usize;
			if e.src == Src::Local(l) {
				self.put(e, e.slot);
				self.stack[i].src = Src::Slot;
				self.lazy -= 1;
			}
		}
	}

	// Blocks

	fn enter(&mut self, is: Is, ty: BlockType, at: usize) -> Res<()> {
		let p = if is == Is::Func { Vec::new() } else { self.params(ty) };
		if is != Is::Func {
			self.flush(p.len());
			self.pop_all(&p)?;
		}
		let (height, slot, set) = (self.stack.len(), self.next(), self.set.len());
		let dead = self.dead();
		self.push_all(&p);
		self.last = None;
		let at = if is == Is::Loop { self.m.code.len() } else { at };
		self.ctls.push(Ctl { is, ty, height, slot, dead, any: false, patches: Vec::new(), at, set, catches: Vec::new() });
		Ok(())
	}
	fn block_type(&mut self) -> Res<BlockType> {
		if self.r.peek() == 0x40 {
			self.r.u8()?;
			return Ok(BlockType::Empty);
		}
		// a value type is a negative number of one byte
		if self.r.peek() & 0xc0 == 0x40 {
			return Ok(BlockType::One(self.m.valtype(self.r)?));
		}
		let i = self.r.s33()?;
		if i < 0 {
			return bad("malformed block type");
		}
		let t = self.m.tid(i as u32)?;
		if self.m.types.func(t).is_none() {
			return Err(format!("type {i} is not a function type"));
		}
		Ok(BlockType::Func(t))
	}
	fn label(&self, depth: u32) -> Res<(usize, Vec<ValType>)> {
		if depth as usize >= self.ctls.len() {
			return Err(format!("unknown label {depth}"));
		}
		let i = self.ctls.len() - 1 - depth as usize;
		let c = &self.ctls[i];
		Ok((i, if c.is == Is::Loop { self.params(c.ty) } else { self.results(c.ty) }))
	}
	fn unreachable(&mut self) {
		let c = self.ctls.last_mut().unwrap();
		c.dead = true;
		c.any = true;
		let h = c.height;
		while self.stack.len() > h {
			let e = self.stack.pop().unwrap();
			self.lazy -= matches!(e.src, Src::Local(_)) as usize;
		}
		self.last = None;
	}
	// Checks the top of the stack is what a label takes, & gives it those types
	fn check(&mut self, t: &[ValType]) -> Res<()> {
		let c = self.ctls.last().unwrap();
		let (h, any) = (c.height, c.any);
		if self.stack.len() - h < t.len() {
			if !any {
				return bad("type mismatch: not enough on the stack");
			}
			self.pop_all(t)?;
			self.push_all(t);
			return Ok(());
		}
		let from = self.stack.len() - t.len();
		for (i, t) in t.iter().enumerate() {
			self.expect(self.stack[from + i].ty, *t)?;
			// what's unknown in dead code gets a width here, which has no use as it makes no code
			self.stack[from + i].ty = *t;
		}
		Ok(())
	}
	fn patch(&mut self, p: Patch, to: usize) {
		match p {
			Patch::Code(at) => self.m.code[at] = self.m.code[at] & 0xffff_ffff | (to as u64) << 32,
			Patch::Catch(h, i) => self.m.handlers[h].catches[i].target = to as u32,
		}
	}
	// Whether the n on top have to move for a branch to label i
	fn moves(&self, i: usize, n: usize) -> bool {
		let mut to = self.ctls[i].slot;
		self.ctls[i].is == Is::Func
			|| self.stack[self.stack.len() - n..].iter().any(|e| {
				let ok = e.src == Src::Slot && e.slot == to;
				to += e.ty.width();
				!ok
			})
	}
	// Emits a jump to label i, with the n on top. The stack stays as it is
	fn jump(&mut self, i: usize, n: usize) {
		if self.dead() {
			return;
		}
		let from = self.stack.len() - n;
		if self.ctls[i].is == Is::Func {
			return self.leave(n);
		}
		let mut to = self.ctls[i].slot;
		// they go down, or stay, so none is written over before it's read
		for j in from..self.stack.len() {
			let e = self.stack[j];
			self.put(e, to);
			to += e.ty.width();
		}
		self.emit(word32(Op::Br, 0, 0));
		self.target(i);
	}
	// The last word is a branch to label i
	fn target(&mut self, i: usize) {
		if self.dead() {
			return;
		}
		let at = self.m.code.len() - 1;
		if self.ctls[i].is == Is::Loop {
			self.patch(Patch::Code(at), self.ctls[i].at);
		} else {
			self.ctls[i].patches.push(Patch::Code(at));
		}
	}
	// Returns the n on top
	fn leave(&mut self, n: usize) {
		let from = self.stack.len() - n;
		if n == 1 && self.stack[from].ty != V128 {
			let e = self.stack[from];
			let s = self.slot(e);
			return self.emit(word(Op::Ret1, s, 0, 0));
		}
		let mut w = 0;
		for j in from..self.stack.len() {
			let e = self.stack[j];
			if e.src != Src::Slot {
				self.put(e, e.slot);
			}
			w += e.ty.width();
		}
		let s = if n == 0 { 0 } else { self.stack[from].slot };
		self.emit(word(Op::RetN, s as u16, w as u16, 0));
	}
	// A branch to label i with the n on top. yes is the op for it, & no the opposite. x is a second word, if there's one
	fn branch(&mut self, i: usize, n: usize, yes: u64, no: u64, x: Option<u64>) {
		if self.dead() {
			return;
		}
		let mv = self.moves(i, n);
		self.emit(if mv { no } else { yes });
		if let Some(x) = x {
			self.emit(x);
		}
		if !mv {
			return self.target(i);
		}
		let at = self.m.code.len() - 1;
		self.jump(i, n);
		self.patch(Patch::Code(at), self.m.code.len());
		self.last = None;
	}
	// The ops to branch when e isn't 0, & when it is. A compare that was just made is made part of them
	fn cond(&mut self, e: Ent) -> (u64, u64, Option<u64>) {
		if let (Some(at), Src::Slot) = (self.last, e.src) {
			let w = self.m.code[at];
			let (o, a, b, c) = (w as u16, (w >> 16) as u16, (w >> 32) as u16, (w >> 48) as u16);
			if o < Op::BrEq32 as u16 && a as u32 == e.slot {
				self.m.code.pop();
				self.last = None;
				if c == 0 && o | 1 == Op::Ne32I as u16 {
					let (y, n) = (word(Op::BrIf, b, 0, 0), word(Op::BrIfZ, b, 0, 0));
					return if o & 1 == 1 { (y, n, None) } else { (n, y, None) };
				}
				let f = |o| word(op(Op::BrEq32, o), b, c, 0);
				return (f(o), f(o ^ 1), Some(0));
			}
		}
		let s = self.slot(e);
		(word(Op::BrIf, s, 0, 0), word(Op::BrIfZ, s, 0, 0), None)
	}

	fn end(&mut self) -> Res<()> {
		let results = self.results(self.ctls.last().unwrap().ty);
		self.check(&results)?;
		if self.stack.len() != self.ctls.last().unwrap().height + results.len() {
			return bad("type mismatch: values remaining on the stack at end of block");
		}
		let i = self.ctls.len() - 1;
		if self.ctls[i].is == Is::Func {
			if !self.ctls[i].dead {
				self.leave(results.len());
			}
			self.ctls.pop();
			return Ok(());
		}
		if self.ctls[i].is == Is::If && self.params(self.ctls[i].ty) != results {
			// with no else, what goes in comes out
			let p = self.params(self.ctls[i].ty);
			if p.len() != results.len() || !p.iter().zip(&results).all(|(a, b)| self.m.types.sub(*a, *b)) {
				return bad("type mismatch: if without else");
			}
		}
		self.flush(results.len());
		if self.ctls[i].is == Is::Try {
			self.handler(i)?;
		}
		let c = self.ctls.pop().unwrap();
		let here = self.m.code.len();
		// one from dead code has no patches, but for an if's
		for p in c.patches {
			self.patch(p, here);
		}
		if c.is == Is::If && c.at != 0 {
			self.patch(Patch::Code(c.at), here);
		}
		self.reset(c.set);
		while self.stack.len() > c.height {
			self.any_raw();
		}
		self.push_all(&results);
		self.last = None;
		Ok(())
	}
	fn any_raw(&mut self) {
		let e = self.stack.pop().unwrap();
		self.lazy -= matches!(e.src, Src::Local(_)) as usize;
	}
	fn reset(&mut self, n: usize) {
		for l in self.set.drain(n..) {
			self.isset[l as usize] = false;
		}
	}

	// At the end of try_table i: where its catches go
	fn handler(&mut self, i: usize) -> Res<()> {
		let (from, to) = (self.ctls[i].at, self.m.code.len());
		let catches = core::mem::take(&mut self.ctls[i].catches);
		// it can be reached when what's around it can
		if from == to || self.ctls[i - 1].dead {
			return Ok(());
		}
		let h = self.m.handlers.len();
		self.m.handlers.push(Handler { from: from as u32, to: to as u32, catches: Vec::new() });
		let was = core::mem::replace(&mut self.ctls[i].dead, false);
		let mut over = None;
		for (n, (tag, exn, depth)) in catches.into_iter().enumerate() {
			// the label counts from outside of the try
			let l = i - 1 - depth as usize;
			let mut c = Catch { tag, exn, target: 0, slot: self.ctls[l].slot };
			match self.ctls[l].is {
				Is::Loop => c.target = self.ctls[l].at as u32,
				Is::Func => {
					if over.is_none() && !was {
						over = Some(self.m.code.len());
						self.emit(word32(Op::Br, 0, 0));
					}
					c.target = self.m.code.len() as u32;
					let w = width(&self.results(self.ctls[l].ty));
					self.emit(word(Op::RetN, c.slot as u16, w as u16, 0));
				}
				_ => self.ctls[l].patches.push(Patch::Catch(h, n)),
			}
			self.m.handlers[h].catches.push(c);
		}
		if let Some(at) = over {
			self.patch(Patch::Code(at), self.m.code.len());
		}
		self.ctls[i].dead = was;
		Ok(())
	}

	fn binary(&mut self, c: u8, ty: ValType, out: ValType) -> Res<()> {
		let mut y = self.pop(ty)?;
		let mut x = self.pop(ty)?;
		let long = ty == I64;
		// how a constant looks as an i16
		let small = |e: Ent| {
			let Src::Const(v) = e.src else { return None };
			let v = if long { v as i64 } else { v as i32 as i64 };
			(-32767..32767).contains(&v).then_some(v as i16)
		};
		let (cmp, arith, pick) = if long { (Op::Eq64, Op::Add64, 0x51) } else { (Op::Eq32, Op::Add32, 0x46) };
		let sum = if long { 0x7c } else { 0x6a };
		if ty == I32 || long {
			if (pick..pick + 10).contains(&c) {
				// eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u, as eq ne lt_s ge_s lt_u ge_u
				let i = c - pick;
				let unsigned = i > 1 && i & 1 == 1;
				if i < 2
					&& let Src::Const(_) = x.src
				{
					core::mem::swap(&mut x, &mut y);
				}
				if let Some(v) = small(y) {
					// x > v is x >= v + 1, but for the largest unsigned
					let past = matches!(i, 4..=7);
					if !(past && unsigned && v == -1) {
						let o = [0, 1, 2, 4, 3, 5, 2, 4, 3, 5][i as usize];
						let b = self.slot(x);
						self.result(op(cmp, 6 + o), b, (v + past as i16) as u16, out);
						return Ok(());
					}
				}
				let (o, swap) = [(0, false), (1, false), (2, false), (4, false), (2, true), (4, true), (3, true), (5, true), (3, false), (5, false)][i as usize];
				let (a, b) = (self.slot(x), self.slot(y));
				let (a, b) = if swap { (b, a) } else { (a, b) };
				self.result(op(cmp, o), a, b, out);
				return Ok(());
			}
			// add sub mul div_s div_u rem_s rem_u and or xor shl shr_s shr_u rotl rotr
			let i = (c - sum) as usize;
			let o = [0, 99, 1, 99, 99, 99, 99, 2, 3, 4, 5, 6, 7, 99, 99][i];
			if o < 5
				&& let Src::Const(_) = x.src
			{
				core::mem::swap(&mut x, &mut y);
			}
			let v = small(y);
			if let (1, Some(v)) = (i, v) {
				let b = self.slot(x);
				self.result(op(arith, 8), b, -v as u16, out);
				return Ok(());
			}
			if let (0..8, Some(v)) = (o, v) {
				let b = self.slot(x);
				self.result(op(arith, 8 + o), b, v as u16, out);
				return Ok(());
			}
			let (a, b) = (self.slot(x), self.slot(y));
			match i {
				_ if o < 8 => self.result(op(arith, o), a, b, out),
				1 => self.result(if long { Op::Sub64 } else { Op::Sub32 }, a, b, out),
				3..=6 => self.result(op(if long { Op::DivS64 } else { Op::DivS32 }, i as u16 - 3), a, b, out),
				_ => self.result2(Op::Bin, a, b, c as u64, out),
			}
			return Ok(());
		}
		let (a, b) = (self.slot(x), self.slot(y));
		match c {
			0xa0..=0xa3 => self.result(op(Op::AddF, c as u16 - 0xa0), a, b, out),
			0x61..=0x63 => self.result(op(Op::EqF, c as u16 - 0x61), a, b, out),
			0x64 => self.result(Op::LtF, b, a, out),
			0x65 => self.result(Op::LeF, a, b, out),
			0x66 => self.result(Op::LeF, b, a, out),
			_ => self.result2(Op::Bin, a, b, c as u64, out),
		}
		Ok(())
	}

	fn unary(&mut self, c: u8, ty: ValType, out: ValType) -> Res<()> {
		let e = self.pop(ty)?;
		match c {
			0x45 | 0x50 => {
				if let (Some(at), Src::Slot, 0x45) = (self.last, e.src, c) {
					let w = self.m.code[at];
					if (w as u16) < Op::BrEq32 as u16 && (w >> 16) as u16 as u32 == e.slot {
						// not of a compare is its opposite
						self.m.code[at] ^= 1;
						self.push(out);
						return Ok(());
					}
				}
				let b = self.slot(e);
				self.result(if c == 0x45 { Op::Eq32I } else { Op::Eq64I }, b, 0, out);
			}
			// these leave the bits as they are. Whoever reads an i32 looks at the low half only
			0xa7 | 0xbc..=0xbf => {
				let src = match e.src {
					Src::Const(v) if c == 0xa7 => Src::Const(v as u32 as u64),
					s => s,
				};
				self.push_src(out, src);
			}
			0xac | 0xad => {
				if let Src::Const(v) = e.src {
					let v = if c == 0xac { v as i32 as i64 as u64 } else { v as u32 as u64 };
					self.push_src(out, Src::Const(v));
				} else {
					let b = self.slot(e);
					self.result(if c == 0xac { Op::ExtS } else { Op::ExtU }, b, 0, out);
				}
			}
			_ => {
				let b = self.slot(e);
				self.result(Op::Un, b, c as u16, out);
			}
		}
		Ok(())
	}

	// Memory

	fn mem(&self, i: u32) -> Res<MemType> {
		self.m.mems.get(i as usize).copied().ok_or_else(|| format!("unknown memory {i}"))
	}
	// A load or store's memory & offset
	fn memarg(&mut self, log: u32) -> Res<(u32, u64, bool)> {
		let mut align = self.r.u32()?;
		let mut mem = 0;
		if (64..128).contains(&align) {
			align -= 64;
			mem = self.r.u32()?;
		}
		if align >= 64 {
			return bad("malformed memop flags");
		}
		let off = self.r.u64()?;
		let m = self.mem(mem)?;
		if align > log {
			return bad("alignment must not be larger than natural");
		}
		if !m.wide && off >> 32 != 0 {
			return bad("offset out of range");
		}
		Ok((mem, off, m.wide))
	}
	// k is which of the ops from L8U on. Its slots are a & b as they have them
	fn access(&mut self, k: u16, a: u16, b: u16, (mem, off, wide): (u32, u64, bool)) {
		if mem == 0 && !wide {
			if off < 0x10000 {
				self.emit(word(op(Op::L8U, k), a, b, off as u16));
			} else {
				self.emit2(word(op(Op::L8UFar, k), a, b, 0), off);
			}
		} else {
			self.emit(word(Op::MemX, a, b, k));
			self.emit2(off, mem as u64 | (wide as u64) << 32);
		}
	}
	fn load(&mut self, k: u16, log: u32, ty: ValType) -> Res<()> {
		let m = self.memarg(log)?;
		let e = self.pop(Self::addr(m.2))?;
		let b = self.slot(e);
		let a = self.next() as u16;
		self.access(k, a, b, m);
		if m.0 == 0 && !m.2 && m.1 < 0x10000 && !self.dead() {
			self.last = Some(self.m.code.len() - 1);
		}
		self.push(ty);
		Ok(())
	}
	fn store(&mut self, k: u16, log: u32, ty: ValType) -> Res<()> {
		let m = self.memarg(log)?;
		let v = self.pop(ty)?;
		let e = self.pop(Self::addr(m.2))?;
		let (a, b) = (self.slot(e), self.slot(v));
		self.access(k, a, b, m);
		Ok(())
	}

	// Calls

	// Sets up the args for a func of type t, giving where they start
	fn call(&mut self, t: u32, tail: bool) -> Res<u16> {
		let f = self.m.types.func(t).unwrap().clone();
		if tail {
			let want = self.results(self.ctls[0].ty);
			if want.len() != f.results.len() || !f.results.iter().zip(&want).all(|(a, b)| self.m.types.sub(*a, *b)) {
				return bad("type mismatch: tail call's results");
			}
		}
		let a = self.args(&f.params)?;
		self.push_all(&f.results);
		Ok(a)
	}
	// After a tail call. One to the host comes back, so there's a return
	fn tail(&mut self, t: u32) {
		let n = self.m.types.func(t).unwrap().results.len();
		self.leave(n);
		self.unreachable();
	}
	// call_ref & call_indirect have a slot to read before the args get theirs. It's above them, so they don't get in its way
	fn callee(&mut self, e: Ent) -> u16 {
		self.slot(e)
	}

	fn typed(&mut self) -> Res<u32> {
		let i = self.r.u32()?;
		self.m.tid(i)
	}
	fn functype(&mut self) -> Res<u32> {
		let t = self.typed()?;
		if self.m.types.func(t).is_none() { bad("expected a function type") } else { Ok(t) }
	}
	fn table(&mut self) -> Res<(u32, TableType)> {
		let i = self.r.u32()?;
		match self.m.tables.get(i as usize) {
			Some(t) if i < 0x10000 => Ok((i, *t)),
			_ => Err(format!("unknown table {i}")),
		}
	}
	fn global(&mut self) -> Res<(u32, GlobalType)> {
		let i = self.r.u32()?;
		self.m.globals.get(i as usize).map(|g| (i, *g)).ok_or_else(|| format!("unknown global {i}"))
	}
	fn local(&mut self) -> Res<(u32, ValType, u16)> {
		let i = self.r.u32()?;
		match self.locals.get(i as usize) {
			Some(t) => Ok((i, *t, self.lslot[i as usize] as u16)),
			None => Err(format!("unknown local {i}")),
		}
	}
	fn set_local(&mut self, i: u32, l: u16, e: Ent) {
		if !self.isset[i as usize] {
			self.isset[i as usize] = true;
			self.set.push(i);
		}
		if e.src == Src::Local(l) {
			return;
		}
		self.keep(l);
		if let (Some(at), Src::Slot) = (self.last, e.src) {
			let w = self.m.code[at];
			if (w >> 16) as u16 as u32 == e.slot {
				// the op can put it there itself
				self.m.code[at] = w & !0xffff_0000 | (l as u64) << 16;
				self.last = None;
				return;
			}
		}
		self.put(e, l as u32);
	}

	fn misc(&mut self, m: Misc, t: &[ValType], x: u32, y: u32, out: Option<ValType>) -> Res<()> {
		let a = self.args(t)?;
		self.max = self.max.max(a as u32 + 1);
		self.emit2(word(Op::Misc, a, m as u16, 0), x as u64 | (y as u64) << 32);
		if let Some(t) = out {
			self.push(t);
		}
		Ok(())
	}

	fn array(&mut self) -> Res<(u32, Field)> {
		let t = self.typed()?;
		match self.m.types.comp(t) {
			Comp::Array(f) => Ok((t, *f)),
			_ => bad("expected an array type"),
		}
	}
	fn data(&mut self) -> Res<u32> {
		let i = self.r.u32()?;
		match self.m.ndatas {
			None => bad("data count section required"),
			Some(n) if i < n => Ok(i),
			_ => Err(format!("unknown data segment {i}")),
		}
	}
	fn elem(&mut self) -> Res<(u32, ValType)> {
		let i = self.r.u32()?;
		self.m.elems.get(i as usize).map(|e| (i, e.ty)).ok_or_else(|| format!("unknown elem segment {i}"))
	}
	fn cast_type(&mut self, e: Ent, nullable: bool) -> Res<(Heap, ValType)> {
		let h = self.m.heap(self.r)?;
		let ok = match e.ty {
			ValType::Ref(_, f) => f == Heap::Bot || self.m.types.top(f) == self.m.types.top(h),
			_ => e.ty == ValType::Bot,
		};
		if ok { Ok((h, ValType::Ref(nullable, h))) } else { bad("type mismatch: a cast to another hierarchy") }
	}

	fn op(&mut self, c: u8) -> Res<()> {
		if self.konst && !matches!(c, 0x0b | 0x23 | 0x41..=0x44 | 0x6a..=0x6c | 0x7c..=0x7e | 0xd0 | 0xd2 | 0xfb | 0xfd) {
			return bad("constant expression required");
		}
		match c {
			0x00 => {
				self.emit(word(Op::Unreachable, 0, 0, 0));
				self.unreachable();
			}
			0x01 => {}
			0x02 | 0x03 => {
				let t = self.block_type()?;
				self.enter(if c == 2 { Is::Block } else { Is::Loop }, t, 0)?;
			}
			0x04 => {
				let t = self.block_type()?;
				let e = self.pop(I32)?;
				// a compare has to be the last op when cond looks. What flush adds comes before it, as it only copies locals
				let n = self.params(t).len();
				let flushed = self.lazy > 0 || self.stack[self.stack.len().saturating_sub(n)..].iter().any(|e| e.src != Src::Slot);
				let mut e = e;
				if flushed {
					let s = self.slot(e);
					if s as u32 != e.slot || e.src != Src::Slot {
						e.src = Src::Local(s);
					}
					self.flush(n);
				}
				let (_, no, x) = self.cond(e);
				self.emit(no);
				if let Some(x) = x {
					self.emit(x);
				}
				let at = if self.dead() { 0 } else { self.m.code.len() - 1 };
				self.enter(Is::If, t, at)?;
			}
			0x05 => {
				let c = self.ctls.last().unwrap();
				if c.is != Is::If {
					return bad("else without if");
				}
				let ty = c.ty;
				let i = self.ctls.len() - 1;
				let results = self.results(ty);
				self.check(&results)?;
				if self.stack.len() != self.ctls[i].height + results.len() {
					return bad("type mismatch: values remaining on the stack at end of block");
				}
				self.jump(i, results.len());
				let at = self.ctls[i].at;
				if at != 0 {
					self.patch(Patch::Code(at), self.m.code.len());
				}
				self.unreachable();
				let set = self.ctls[i].set;
				self.reset(set);
				self.ctls[i].is = Is::Else;
				self.ctls[i].dead = self.ctls[i - 1].dead;
				self.ctls[i].any = false;
				let p = self.params(ty);
				self.push_all(&p);
			}
			0x0b => self.end()?,
			0x08 => {
				let i = self.r.u32()?;
				let Some(&t) = self.m.tags.get(i as usize) else { return Err(format!("unknown tag {i}")) };
				let p = self.m.types.func(t).unwrap().params.clone();
				let a = self.args(&p)?;
				self.emit(word32(Op::Throw, a, i));
				self.unreachable();
			}
			0x0a => {
				let e = self.pop(null(Heap::Exn))?;
				let s = self.slot(e);
				self.emit(word(Op::ThrowRef, s, 0, 0));
				self.unreachable();
			}
			0x0c => {
				let d = self.r.u32()?;
				let (i, t) = self.label(d)?;
				self.check(&t)?;
				self.jump(i, t.len());
				self.unreachable();
			}
			0x0d => {
				let d = self.r.u32()?;
				let e = self.pop(I32)?;
				let (i, t) = self.label(d)?;
				self.check(&t)?;
				let (y, n, x) = self.cond(e);
				self.branch(i, t.len(), y, n, x);
			}
			0x0e => {
				let n = self.r.u32()? as usize;
				if n > self.r.end - self.r.at {
					return bad("length out of bounds");
				}
				let mut to = Vec::new();
				for _ in 0..n + 1 {
					to.push(self.r.u32()?);
				}
				let e = self.pop(I32)?;
				let s = self.slot(e);
				let (_, first) = self.label(to[n])?;
				let arity = first.len();
				let at = self.m.code.len() + 1;
				self.emit(word32(Op::BrTable, s, n as u32));
				for _ in 0..n + 1 {
					self.emit(0);
				}
				// where to go for each label seen so far, when values move
				let mut stubs: Vec<(usize, usize)> = Vec::new();
				let mut seen = alloc::collections::BTreeSet::new();
				for (k, d) in to.into_iter().enumerate() {
					let (i, t) = self.label(d)?;
					if t.len() != arity {
						return bad("type mismatch: br_table targets have different numbers of values");
					}
					// each is checked on its own, as the stack keeps its types
					if seen.insert(i) {
						let have = (self.stack.clone(), self.lazy);
						self.check(&t)?;
						(self.stack, self.lazy) = have;
					}
					if self.dead() {
						continue;
					}
					if !self.moves(i, arity) {
						if self.ctls[i].is == Is::Loop {
							self.patch(Patch::Code(at + k), self.ctls[i].at);
						} else {
							self.ctls[i].patches.push(Patch::Code(at + k));
						}
					} else {
						let stub = match stubs.iter().find(|s| s.0 == i) {
							Some(s) => s.1,
							None => {
								let here = self.m.code.len();
								stubs.push((i, here));
								self.jump(i, arity);
								here
							}
						};
						self.patch(Patch::Code(at + k), stub);
					}
				}
				self.unreachable();
			}
			0x0f => {
				let t = self.results(self.ctls[0].ty);
				self.check(&t)?;
				if !self.dead() {
					self.leave(t.len());
				}
				self.unreachable();
			}
			0x10 | 0x12 => {
				let f = self.r.u32()?;
				let Some(&t) = self.m.funcs.get(f as usize) else { return Err(format!("unknown function {f}")) };
				let tail = c == 0x12;
				let a = self.call(t, tail)?;
				if (f as usize) < self.m.nfuncs {
					self.emit(word32(if tail { Op::TailI } else { Op::CallI }, a, f));
				} else {
					// it may not be compiled yet, so its target is filled in at the end
					self.emit(word32(if tail { Op::Tail } else { Op::Call }, a, f - self.m.nfuncs as u32));
					if !self.dead() {
						self.calls.push(self.m.code.len() - 1);
					}
				}
				if tail {
					self.tail(t);
				}
			}
			0x11 | 0x13 => {
				let t = self.functype()?;
				let (i, tab) = self.table()?;
				self.expect(tab.elem, null(Heap::Func))?;
				let e = self.pop(Self::addr(tab.wide))?;
				let s = self.callee(e);
				let tail = c == 0x13;
				let a = self.call(t, tail)?;
				self.emit2(word(if tail { Op::TailInd } else { Op::CallInd }, a, s, tab.wide as u16), i as u64 | (t as u64) << 32);
				if tail {
					self.tail(t);
				}
			}
			0x14 | 0x15 => {
				let t = self.functype()?;
				let e = self.pop(null(Heap::Type(t)))?;
				let s = self.callee(e);
				let tail = c == 0x15;
				let a = self.call(t, tail)?;
				self.emit(word(if tail { Op::TailRef } else { Op::CallRef }, a, s, 0));
				if tail {
					self.tail(t);
				}
			}
			0x1a => {
				self.any()?;
			}
			0x1b | 0x1c => {
				let mut ty = None;
				if c == 0x1c {
					if self.r.u32()? != 1 {
						return bad("invalid result arity");
					}
					ty = Some(self.m.valtype(self.r)?);
				}
				let k = self.pop(I32)?;
				let (y, x) = match ty {
					Some(t) => (self.pop(t)?, self.pop(t)?),
					None => {
						let (y, x) = (self.any()?, self.any()?);
						if matches!(x.ty, ValType::Ref(..)) || matches!(y.ty, ValType::Ref(..)) {
							return bad("type mismatch: select on references needs a type");
						}
						if x.ty != y.ty && x.ty != ValType::Bot && y.ty != ValType::Bot {
							return bad("type mismatch: select");
						}
						(y, x)
					}
				};
				let t = ty.unwrap_or(if x.ty == ValType::Bot { y.ty } else { x.ty });
				let k = self.slot(k);
				let (b, c) = (self.slot(x), self.slot(y));
				self.result2(if t == V128 { Op::Select2 } else { Op::Select }, b, c, k as u64, t);
			}
			0x1f => {
				let t = self.block_type()?;
				let mut catches = Vec::new();
				for _ in 0..self.r.u32()? {
					let k = self.r.u8()?;
					if k > 3 {
						return bad("malformed catch");
					}
					let mut got = Vec::new();
					let mut tag = None;
					if k < 2 {
						let i = self.r.u32()?;
						let Some(&t) = self.m.tags.get(i as usize) else { return Err(format!("unknown tag {i}")) };
						got = self.m.types.func(t).unwrap().params.clone();
						tag = Some(i);
					}
					if k & 1 == 1 {
						got.push(ValType::Ref(false, Heap::Exn));
					}
					let d = self.r.u32()?;
					let (_, want) = self.label(d)?;
					if got.len() != want.len() || !got.iter().zip(&want).all(|(a, b)| self.m.types.sub(*a, *b)) {
						return bad("type mismatch: catch label");
					}
					catches.push((tag, k & 1 == 1, d));
				}
				self.enter(Is::Try, t, 0)?;
				let at = self.m.code.len();
				let c = self.ctls.last_mut().unwrap();
				(c.at, c.catches) = (at, catches);
			}
			0x20 => {
				let (i, t, l) = self.local()?;
				if !self.isset[i as usize] {
					return Err(format!("uninitialized local {i}"));
				}
				self.push_src(t, Src::Local(l));
			}
			0x21 | 0x22 => {
				let (i, t, l) = self.local()?;
				let e = self.pop(t)?;
				self.set_local(i, l, e);
				if c == 0x22 {
					let src = if let Src::Const(_) = e.src { e.src } else { Src::Local(l) };
					self.push_src(t, src);
				}
			}
			0x23 => {
				let (i, g) = self.global()?;
				if self.konst && g.mutable {
					return bad("constant expression required");
				}
				if let Some(v) = self.m.gconst[i as usize] {
					self.push_src(g.ty, Src::Const(v));
				} else if g.ty == V128 {
					self.result2(Op::G128, 0, 0, i as u64, V128);
				} else {
					let a = self.next() as u16;
					let n = self.m.nglobals as u32;
					self.emit(if i < n { word32(Op::GGetI, a, i) } else { word32(Op::GGet, a, self.m.gslot[(i - n) as usize]) });
					if !self.dead() {
						self.last = Some(self.m.code.len() - 1);
					}
					self.push(g.ty);
				}
			}
			0x24 => {
				let (i, g) = self.global()?;
				if !g.mutable {
					return bad("global is immutable");
				}
				let e = self.pop(g.ty)?;
				let s = self.slot(e);
				let n = self.m.nglobals as u32;
				if g.ty == V128 {
					self.emit2(word(Op::G128, s, 0, 1), i as u64);
				} else {
					self.emit(if i < n { word32(Op::GSetI, s, i) } else { word32(Op::GSet, s, self.m.gslot[(i - n) as usize]) });
				}
			}
			0x25 => {
				let (i, t) = self.table()?;
				let e = self.pop(Self::addr(t.wide))?;
				let b = self.wide(e, t.wide);
				self.result(Op::TGet, b, i as u16, t.elem);
			}
			0x26 => {
				let (i, t) = self.table()?;
				let v = self.pop(t.elem)?;
				let e = self.pop(Self::addr(t.wide))?;
				let v = self.slot(v);
				let a = self.wide(e, t.wide);
				self.emit(word(Op::TSet, a, v, i as u16));
			}
			// loads: i32 i64 f32 f64, then i32's narrow ones & i64's
			0x28 => self.load(6, 2, I32)?,
			0x29 => self.load(8, 3, I64)?,
			0x2a => self.load(6, 2, F32)?,
			0x2b => self.load(8, 3, F64)?,
			0x2c => self.load(1, 0, I32)?,
			0x2d => self.load(0, 0, I32)?,
			0x2e => self.load(4, 1, I32)?,
			0x2f => self.load(3, 1, I32)?,
			0x30 => self.load(2, 0, I64)?,
			0x31 => self.load(0, 0, I64)?,
			0x32 => self.load(5, 1, I64)?,
			0x33 => self.load(3, 1, I64)?,
			0x34 => self.load(7, 2, I64)?,
			0x35 => self.load(6, 2, I64)?,
			0x36 => self.store(12, 2, I32)?,
			0x37 => self.store(13, 3, I64)?,
			0x38 => self.store(12, 2, F32)?,
			0x39 => self.store(13, 3, F64)?,
			0x3a => self.store(10, 0, I32)?,
			0x3b => self.store(11, 1, I32)?,
			0x3c => self.store(10, 0, I64)?,
			0x3d => self.store(11, 1, I64)?,
			0x3e => self.store(12, 2, I64)?,
			0x3f => {
				let i = self.r.u32()?;
				let m = self.mem(i)?;
				let a = self.next() as u16;
				self.emit(word32(Op::MemSize, a, i));
				self.push(Self::addr(m.wide));
			}
			0x40 => {
				let i = self.r.u32()?;
				let t = Self::addr(self.mem(i)?.wide);
				let e = self.pop(t)?;
				let b = self.slot(e);
				self.result2(Op::MemGrow, b, 0, i as u64, t);
			}
			0x41 => {
				let v = self.r.s32()?;
				self.push_src(I32, Src::Const(v as u32 as u64));
			}
			0x42 => {
				let v = self.r.s64()?;
				self.push_src(I64, Src::Const(v as u64));
			}
			0x43 => {
				let b = self.r.bytes(4)?;
				self.push_src(F32, Src::Const(u32::from_le_bytes(b.try_into().unwrap()) as u64));
			}
			0x44 => {
				let b = self.r.bytes(8)?;
				self.push_src(F64, Src::Const(u64::from_le_bytes(b.try_into().unwrap())));
			}
			0x45..=0xc4 => {
				let (t, n, out) = number(c);
				if n == 2 { self.binary(c, t, out)? } else { self.unary(c, t, out)? }
			}
			0xd0 => {
				let h = self.m.heap(self.r)?;
				self.push_src(null(h), Src::Const(0));
			}
			0xd1 => {
				let (e, ..) = self.pop_ref()?;
				let b = self.slot(e);
				self.result(Op::Eq32I, b, 0, I32);
			}
			0xd2 => {
				let i = self.r.u32()?;
				let Some(&t) = self.m.funcs.get(i as usize) else { return Err(format!("unknown function {i}")) };
				if self.konst {
					self.m.refs.insert(i);
				} else if !self.m.refs.contains(&i) {
					return bad("undeclared function reference");
				}
				let a = self.next() as u16;
				self.emit(word32(Op::RefFunc, a, i));
				self.push(ValType::Ref(false, Heap::Type(t)));
			}
			0xd3 => {
				let (y, x) = (self.pop(null(Heap::Eq))?, self.pop(null(Heap::Eq))?);
				let (b, c) = (self.slot(x), self.slot(y));
				self.result(Op::Eq32, b, c, I32);
			}
			0xd4 => {
				let (e, _, h) = self.pop_ref()?;
				let s = self.slot(e);
				self.emit(word(Op::NonNull, s, 0, 0));
				self.push_src(ValType::Ref(false, h), if let Src::Const(_) = e.src { Src::Slot } else { e.src });
			}
			0xd5 => {
				let d = self.r.u32()?;
				let (e, _, h) = self.pop_ref()?;
				let (i, t) = self.label(d)?;
				self.check(&t)?;
				let s = self.slot(e);
				self.branch(i, t.len(), word(Op::BrIfZ, s, 0, 0), word(Op::BrIf, s, 0, 0), None);
				self.push_src(ValType::Ref(false, h), if let Src::Const(_) = e.src { Src::Slot } else { e.src });
			}
			0xd6 => {
				let d = self.r.u32()?;
				let (e, _, h) = self.pop_ref()?;
				let (i, t) = self.label(d)?;
				let s = self.slot(e);
				self.push_src(ValType::Ref(false, h), if let Src::Const(_) = e.src { Src::Slot } else { e.src });
				if !matches!(t.last(), Some(ValType::Ref(..))) {
					return bad("type mismatch: br_on_non_null's label takes no reference");
				}
				self.check(&t)?;
				self.branch(i, t.len(), word(Op::BrIf, s, 0, 0), word(Op::BrIfZ, s, 0, 0), None);
				self.any()?;
			}
			0xfb => self.gc()?,
			0xfc => self.bulk()?,
			0xfd => self.vector()?,
			0xfe => return bad("threads are not supported"),
			_ => return Err(format!("illegal opcode 0x{c:02x}")),
		}
		Ok(())
	}

	// The slot of an index that's 64 bits to who reads it
	fn wide(&mut self, e: Ent, wide: bool) -> u16 {
		let s = self.slot(e);
		if wide {
			return s;
		}
		self.max = self.max.max(e.slot + 1);
		self.emit(word(Op::ExtU, e.slot as u16, s, 0));
		e.slot as u16
	}

	fn bulk(&mut self) -> Res<()> {
		let c = self.r.u32()?;
		match c {
			0..8 => {
				let c = 0xc5 + c as u8;
				let (t, _, out) = number(c);
				self.unary(c, t, out)?;
			}
			8 => {
				let d = self.data()?;
				let m = self.r.u32()?;
				let t = Self::addr(self.mem(m)?.wide);
				self.misc(Misc::MemInit, &[t, I32, I32], d, m, None)?;
			}
			9 => {
				let d = self.data()?;
				self.misc(Misc::DataDrop, &[], d, 0, None)?;
			}
			10 => {
				let (to, from) = (self.r.u32()?, self.r.u32()?);
				let (a, b) = (self.mem(to)?.wide, self.mem(from)?.wide);
				self.misc(Misc::MemCopy, &[Self::addr(a), Self::addr(b), Self::addr(a && b)], to, from, None)?;
			}
			11 => {
				let m = self.r.u32()?;
				let t = Self::addr(self.mem(m)?.wide);
				self.misc(Misc::MemFill, &[t, I32, t], m, 0, None)?;
			}
			12 => {
				let (e, ty) = self.elem()?;
				let (i, t) = self.table()?;
				self.expect(ty, t.elem)?;
				self.misc(Misc::TableInit, &[Self::addr(t.wide), I32, I32], e, i, None)?;
			}
			13 => {
				let (e, _) = self.elem()?;
				self.misc(Misc::ElemDrop, &[], e, 0, None)?;
			}
			14 => {
				let ((i, a), (j, b)) = (self.table()?, self.table()?);
				self.expect(b.elem, a.elem)?;
				self.misc(Misc::TableCopy, &[Self::addr(a.wide), Self::addr(b.wide), Self::addr(a.wide && b.wide)], i, j, None)?;
			}
			15 => {
				let (i, t) = self.table()?;
				let a = self.args(&[t.elem, Self::addr(t.wide)])?;
				self.emit(word(Op::TGrow, a, i as u16, 0));
				self.push(Self::addr(t.wide));
			}
			16 => {
				let (i, t) = self.table()?;
				self.misc(Misc::TableSize, &[], i, 0, Some(Self::addr(t.wide)))?;
			}
			17 => {
				let (i, t) = self.table()?;
				let a = Self::addr(t.wide);
				self.misc(Misc::TableFill, &[a, t.elem, a], i, 0, None)?;
			}
			_ => return Err(format!("illegal opcode 0xfc 0x{c:x}")),
		}
		Ok(())
	}

	fn gc(&mut self) -> Res<()> {
		let c = self.r.u32()?;
		if self.konst && !matches!(c, 0 | 1 | 6 | 7 | 8 | 26 | 27 | 28) {
			return bad("constant expression required");
		}
		let new = |t| ValType::Ref(false, Heap::Type(t));
		match c {
			0 | 1 => {
				let t = self.typed()?;
				let Comp::Struct(f) = self.m.types.comp(t) else { return bad("expected a struct type") };
				let f: Vec<ValType> = f.iter().map(|f| f.ty.unpack()).collect();
				if c == 1 && !f.iter().all(|f| f.defaults()) {
					return bad("struct type has a field with no default");
				}
				let a = self.args(if c == 0 { &f } else { &[] })?;
				self.emit(word32(if c == 0 { Op::StructNew } else { Op::StructZero }, a, t));
				self.push(new(t));
			}
			2..=5 => {
				let t = self.typed()?;
				let i = self.r.u32()? as usize;
				let ty = &self.m.types.types[t as usize];
				let Comp::Struct(f) = &ty.sub.comp else { return bad("expected a struct type") };
				let Some(f) = f.get(i).copied() else { return Err(format!("unknown field {i}")) };
				let (at, log) = ty.at[i];
				let at = (at >> log.min(3)) as u16;
				if c == 5 {
					if !f.mutable {
						return bad("field is immutable");
					}
					let v = self.pop(f.ty.unpack())?;
					let e = self.pop(null(Heap::Type(t)))?;
					let (a, b) = (self.slot(e), self.slot(v));
					self.emit(word(op(Op::P8, log as u16), a, b, at));
				} else {
					let o = self.packed(f, c - 2)?;
					let e = self.pop(null(Heap::Type(t)))?;
					let b = self.slot(e);
					self.result(op(Op::G8U, o), b, at, f.ty.unpack());
				}
			}
			6 | 7 => {
				let (t, f) = self.array()?;
				if c == 7 && !f.ty.unpack().defaults() {
					return bad("array type has no default");
				}
				let args = [f.ty.unpack(), I32];
				self.misc(if c == 6 { Misc::ArrayNew } else { Misc::ArrayZero }, &args[c as usize - 6..], t, 0, Some(new(t)))?;
			}
			8 => {
				let (t, f) = self.array()?;
				let n = self.r.u32()?;
				if n > 10000 {
					return bad("array.new_fixed is too long");
				}
				self.misc(Misc::ArrayFixed, &vec![f.ty.unpack(); n as usize], t, n, Some(new(t)))?;
			}
			9 | 18 => {
				let (t, f) = self.array()?;
				if f.ty.unpack().is_ref() {
					return bad("array type is not numeric or vector");
				}
				if c == 18 && !f.mutable {
					return bad("array is immutable");
				}
				let d = self.data()?;
				if c == 9 {
					self.misc(Misc::ArrayData, &[I32, I32], t, d, Some(new(t)))?;
				} else {
					self.misc(Misc::ArrayInitData, &[null(Heap::Type(t)), I32, I32, I32], t, d, None)?;
				}
			}
			10 | 19 => {
				let (t, f) = self.array()?;
				let (e, ty) = self.elem()?;
				self.expect(ty, f.ty.unpack())?;
				if c == 19 && !f.mutable {
					return bad("array is immutable");
				}
				if c == 10 {
					self.misc(Misc::ArrayElem, &[I32, I32], t, e, Some(new(t)))?;
				} else {
					self.misc(Misc::ArrayInitElem, &[null(Heap::Type(t)), I32, I32, I32], t, e, None)?;
				}
			}
			11..=13 => {
				let (t, f) = self.array()?;
				let o = self.packed(f, c - 11)?;
				let i = self.pop(I32)?;
				let e = self.pop(null(Heap::Type(t)))?;
				let (b, c) = (self.slot(e), self.slot(i));
				self.result(op(Op::A8U, o), b, c, f.ty.unpack());
			}
			14 => {
				let (t, f) = self.array()?;
				if !f.mutable {
					return bad("array is immutable");
				}
				let v = self.pop(f.ty.unpack())?;
				let i = self.pop(I32)?;
				let e = self.pop(null(Heap::Type(t)))?;
				let (a, b, c) = (self.slot(e), self.slot(i), self.slot(v));
				self.emit(word(op(Op::W8, f.ty.log() as u16), a, b, c));
			}
			15 => {
				let e = self.pop(null(Heap::Array))?;
				let b = self.slot(e);
				self.result(Op::ALen, b, 0, I32);
			}
			16 => {
				let (t, f) = self.array()?;
				if !f.mutable {
					return bad("array is immutable");
				}
				self.misc(Misc::ArrayFill, &[null(Heap::Type(t)), I32, f.ty.unpack(), I32], t, 0, None)?;
			}
			17 => {
				let ((t, f), (u, g)) = (self.array()?, self.array()?);
				if !f.mutable {
					return bad("array is immutable");
				}
				let ok = match (g.ty, f.ty) {
					(Storage::Val(a), Storage::Val(b)) => self.m.types.sub(a, b),
					(a, b) => a == b,
				};
				if !ok {
					return bad("type mismatch: array types do not match");
				}
				self.misc(Misc::ArrayCopy, &[null(Heap::Type(t)), I32, null(Heap::Type(u)), I32, I32], t, 0, None)?;
			}
			20 | 21 => {
				let (e, ..) = self.pop_ref()?;
				let (h, _) = self.cast_type(e, c == 21)?;
				let b = self.slot(e);
				self.result2(Op::Test, b, (c == 21) as u16, heap_code(h) as u64, I32);
			}
			22 | 23 => {
				let (e, ..) = self.pop_ref()?;
				let (h, t) = self.cast_type(e, c == 23)?;
				let s = self.slot(e);
				self.emit2(word(Op::Cast, s, (c == 23) as u16, 0), heap_code(h) as u64);
				self.push_src(t, if let Src::Const(_) = e.src { Src::Slot } else { e.src });
			}
			24 | 25 => {
				let f = self.r.u8()?;
				if f > 3 {
					return bad("malformed cast flags");
				}
				let d = self.r.u32()?;
				let from = ValType::Ref(f & 1 != 0, self.m.heap(self.r)?);
				let to = ValType::Ref(f & 2 != 0, self.m.heap(self.r)?);
				let (ValType::Ref(fnull, fh), ValType::Ref(tnull, th)) = (from, to) else { unreachable!() };
				self.expect(to, from)?;
				let mut e = self.pop(from)?;
				let s = self.slot(e);
				if let Src::Const(_) = e.src {
					e.src = Src::Slot;
				}
				// what it is when it's not a to
				let rest = ValType::Ref(fnull && !tnull, fh);
				let (go, stay) = if c == 24 { (to, rest) } else { (rest, to) };
				let (i, t) = self.label(d)?;
				self.push_src(go, e.src);
				self.check(&t)?;
				if t.is_empty() {
					return bad("type mismatch: the label takes no reference");
				}
				let w = |fail: u16| word(Op::BrCast, s, tnull as u16 | fail << 1, 0);
				let (y, n) = if c == 24 { (w(0), w(1)) } else { (w(1), w(0)) };
				self.branch(i, t.len(), y, n, Some(heap_code(th) as u64));
				self.any()?;
				self.push_src(stay, e.src);
			}
			26 | 27 => {
				let (e, n, h) = self.pop_ref()?;
				let (from, to) = if c == 26 { (Heap::Extern, Heap::Any) } else { (Heap::Any, Heap::Extern) };
				self.expect(ValType::Ref(n, h), null(from))?;
				self.push_src(ValType::Ref(n, to), e.src);
			}
			28 => {
				let e = self.pop(I32)?;
				let b = self.slot(e);
				self.result(Op::I31New, b, 0, ValType::Ref(false, Heap::I31));
			}
			29 | 30 => {
				let e = self.pop(null(Heap::I31))?;
				let b = self.slot(e);
				self.result(if c == 29 { Op::I31S } else { Op::I31U }, b, 0, I32);
			}
			_ => return Err(format!("illegal opcode 0xfb 0x{c:x}")),
		}
		Ok(())
	}
	// Which get a field or element needs: how is 0 when it's not packed, 1 signed & 2 unsigned
	fn packed(&self, f: Field, how: u32) -> Res<u16> {
		let log = f.ty.log() as u16;
		match (f.ty, how) {
			(Storage::Val(_), 0) => Ok(log + 2),
			(Storage::Val(_), _) | (_, 0) => bad("type mismatch: packed & unpacked gets differ"),
			_ => Ok(log * 2 + (how == 1) as u16),
		}
	}

	fn vector(&mut self) -> Res<()> {
		let c = self.r.u32()?;
		if self.konst && c != 12 {
			return bad("constant expression required");
		}
		match c {
			0 => return self.load(9, 4, V128),
			11 => return self.store(14, 4, V128),
			1..=10 | 92 | 93 | 84..=91 => {
				let log = match c {
					1..=6 | 10 | 93 => 3,
					7..=9 => c - 7,
					92 => 2,
					84..=87 => c - 84,
					_ => c - 88,
				};
				let m = self.memarg(log)?;
				let lane = (84..=91).contains(&c);
				let mut n = 0;
				let mut v = 0;
				if lane {
					n = self.r.u8()?;
					if n >= 16 >> log {
						return bad("invalid lane index");
					}
					let e = self.pop(V128)?;
					v = self.slot(e);
				}
				let e = self.pop(Self::addr(m.2))?;
				let b = self.slot(e);
				let a = self.next() as u16;
				self.emit(word(Op::SimdMem, a, b, v));
				self.emit2(m.1, m.0 as u64 | (m.2 as u64) << 32 | (n as u64) << 40 | (c as u64) << 48);
				if !(88..=91).contains(&c) {
					self.push(V128);
				}
			}
			12 | 13 => {
				let b: [u8; 16] = self.r.bytes(16)?.try_into().unwrap();
				let (x, y) = (u64::from_le_bytes(b[..8].try_into().unwrap()), u64::from_le_bytes(b[8..].try_into().unwrap()));
				let (mut p, mut q) = (0, 0);
				if c == 13 {
					if b.iter().any(|b| *b >= 32) {
						return bad("invalid lane index");
					}
					let (y, x) = (self.pop(V128)?, self.pop(V128)?);
					(p, q) = (self.slot(x), self.slot(y));
				}
				let a = self.next() as u16;
				self.emit(word(if c == 12 { Op::Const128 } else { Op::Shuffle }, a, p, q));
				self.emit2(x, y);
				self.push(V128);
			}
			15..=20 => {
				let e = self.pop([I32, I32, I32, I64, F32, F64][c as usize - 15])?;
				let b = self.slot(e);
				self.result2(Op::Simd, b, 0, c as u64, V128);
			}
			21..=34 => {
				// the lanes there are, what one is, & whether it's put in
				let (n, t, set) = match c {
					21 | 22 => (16, I32, false),
					23 => (16, I32, true),
					24 | 25 => (8, I32, false),
					26 => (8, I32, true),
					27 | 28 => (4, I32, c == 28),
					29 | 30 => (2, I64, c == 30),
					31 | 32 => (4, F32, c == 32),
					_ => (2, F64, c == 34),
				};
				let l = self.r.u8()?;
				if l >= n {
					return bad("invalid lane index");
				}
				let mut y = 0;
				if set {
					let e = self.pop(t)?;
					y = self.slot(e);
				}
				let e = self.pop(V128)?;
				let b = self.slot(e);
				self.result2(Op::Simd, b, y, c as u64 | (l as u64) << 32, if set { V128 } else { t });
			}
			_ => {
				let k = vector(c);
				let (mut z, mut y) = (0, 0);
				if k == b'3' {
					let e = self.pop(V128)?;
					z = self.slot(e);
				}
				if matches!(k, b'2' | b'3' | b's') {
					let e = self.pop(if k == b's' { I32 } else { V128 })?;
					y = self.slot(e);
				}
				if k == b' ' {
					return Err(format!("illegal opcode 0xfd 0x{c:x}"));
				}
				let e = self.pop(V128)?;
				let b = self.slot(e);
				self.result2(Op::Simd, b, y, c as u64 | (z as u64) << 16, if k == b't' { I32 } else { V128 });
			}
		}
		Ok(())
	}
}
