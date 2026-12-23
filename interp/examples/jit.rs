// Runs the wasm spec's tests on what the compiler in jit/ makes. The compiler itself runs on the interpreter, or with -s on
// what it made of itself. See jit/test.sh
//   jit [-s] [-h] JIT.wasm FILE.json ..
//   jit [-s] JIT.wasm FILE.wasm ..    only compiles each, & many copies with random damage: is the same refused as in interp?
// With JITDUMP=FILE, the code of the last module goes in FILE
// -h makes it hard: every check for a tick leaves, & the stack, frames & memories move then
// -c arm or -c riscv runs what it makes in QEMU, which wants jit-arm.wasm or jit-riscv.wasm. See jit/qemu/machine.rs
use interp::{Engine, Extern, Instance, Module, Store};
use std::collections::BTreeMap;
use std::path::Path;

#[path = "../../jit/qemu/machine.rs"]
mod machine;
#[global_allocator]
static ALLOC: machine::Shared = machine::Shared;

// JSON, as much as the tests need

#[derive(Debug, Clone)]
enum Json {
	Text(String),
	List(Vec<Json>),
	Map(BTreeMap<String, Json>),
}
static NONE: Json = Json::Text(String::new());

struct Parse<'a>(&'a [u8], usize);

impl Parse<'_> {
	fn skip(&mut self) -> u8 {
		while matches!(self.0[self.1], b' ' | b'\n' | b',' | b':' | b'\t') {
			self.1 += 1;
		}
		self.0[self.1]
	}
	fn text(&mut self) -> String {
		// names can have any escape, but all that matters is that each is different
		let from = self.1 + 1;
		self.1 = from;
		while self.0[self.1] != b'"' {
			self.1 += if self.0[self.1] == b'\\' { 2 } else { 1 };
		}
		self.1 += 1;
		let s = String::from_utf8(self.0[from..self.1 - 1].to_vec()).unwrap();
		if !s.contains('\\') {
			return s;
		}
		let (mut out, mut c) = (String::new(), s.chars());
		let mut high = 0;
		while let Some(x) = c.next() {
			if x != '\\' {
				out.push(x);
				continue;
			}
			match c.next().unwrap() {
				'n' => out.push('\n'),
				't' => out.push('\t'),
				'r' => out.push('\r'),
				'b' => out.push('\x08'),
				'f' => out.push('\x0c'),
				'u' => {
					let h = (0..4).fold(0, |n, _| n << 4 | c.next().unwrap().to_digit(16).unwrap());
					if h >> 10 == 0x36 {
						high = h;
					} else if h >> 10 == 0x37 {
						out.push(char::from_u32(0x10000 + ((high & 0x3ff) << 10) + (h & 0x3ff)).unwrap());
					} else {
						out.push(char::from_u32(h).unwrap());
					}
				}
				x => out.push(x),
			}
		}
		out
	}
	fn value(&mut self) -> Json {
		match self.skip() {
			b'"' => Json::Text(self.text()),
			b'[' => {
				self.1 += 1;
				let mut v = Vec::new();
				while self.skip() != b']' {
					v.push(self.value());
				}
				self.1 += 1;
				Json::List(v)
			}
			b'{' => {
				self.1 += 1;
				let mut m = BTreeMap::new();
				while self.skip() != b'}' {
					let k = self.text();
					m.insert(k, self.value());
				}
				self.1 += 1;
				Json::Map(m)
			}
			_ => {
				let from = self.1;
				while !matches!(self.0[self.1], b',' | b'}' | b']' | b'\n' | b' ') {
					self.1 += 1;
				}
				Json::Text(String::from_utf8(self.0[from..self.1].to_vec()).unwrap())
			}
		}
	}
}

impl Json {
	fn get(&self, k: &str) -> &Json {
		if let Json::Map(m) = self { m.get(k).unwrap_or(&NONE) } else { &NONE }
	}
	fn text(&self) -> &str {
		if let Json::Text(s) = self { s } else { "" }
	}
	fn list(&self) -> &[Json] {
		if let Json::List(v) = self { v } else { &[] }
	}
	fn num(&self) -> u64 {
		let t = self.text();
		t.parse::<u64>().unwrap_or_else(|_| t.parse::<i64>().unwrap() as u64)
	}
}

// What the compiler gives

const I32: u8 = 0x7f;
const I64: u8 = 0x7e;
const F32: u8 = 0x7d;
const F64: u8 = 0x7c;
const V128: u8 = 0x7b;
const FUNCREF: u8 = 0x70;
const PAGE: usize = 65536;

#[derive(Debug)]
#[allow(dead_code)]
enum Bad {
	// the module is bad, & why
	Invalid(String),
	Todo,
	// it's fine, but what it has needs interp's runtime. spec.rs runs those
	Extra,
	Link(String),
	Trap(String),
}
type Res<T> = Result<T, Bad>;

// An init's ops, & a number for each
type Init = Vec<(u8, u64)>;

struct Mod {
	code: Vec<u8>,
	types: Vec<(Vec<u8>, Vec<u8>)>,
	// module, name, kind, index
	imports: Vec<(String, String, u32, usize)>,
	// type & start
	funcs: Vec<(usize, u32)>,
	tables: Vec<(u8, u32, Option<u32>)>,
	mems: Vec<(u32, Option<u32>)>,
	globals: Vec<(u8, bool, Init)>,
	exports: BTreeMap<String, (u32, usize)>,
	// mode, table, offset, items
	elems: Vec<(u32, usize, Init, Vec<Init>)>,
	datas: Vec<(bool, Init, Vec<u8>)>,
	// slots of each func's frame
	scopes: Vec<u32>,
	start: Option<usize>,
	nimp: [usize; 4],
}

fn leb(b: &[u8], at: &mut usize) -> i64 {
	let (mut v, mut s) = (0, 0);
	loop {
		let c = b[*at];
		*at += 1;
		v |= ((c & 0x7f) as i64) << s;
		s += 7;
		if c & 0x80 == 0 {
			return if s < 64 && c & 0x40 != 0 { v | -1 << s } else { v };
		}
	}
}
fn uleb(b: &[u8], at: &mut usize) -> usize {
	let from = *at;
	let v = leb(b, at);
	let bits = (*at - from) * 7;
	(v as u64 & (!0 >> (64 - bits))) as usize
}
fn init(b: &[u8], at: &mut usize) -> Init {
	let mut v = Vec::new();
	loop {
		let c = b[*at];
		*at += 1;
		let n = match c {
			0x0b => return v,
			0x41 | 0x42 => leb(b, at) as u64,
			0x43 => {
				*at += 4;
				u32::from_le_bytes(b[*at - 4..*at].try_into().unwrap()) as u64
			}
			0x44 => {
				*at += 8;
				u64::from_le_bytes(b[*at - 8..*at].try_into().unwrap())
			}
			0x23 | 0xd0 | 0xd2 => uleb(b, at) as u64,
			0xfd => {
				// v128.const, as its halves
				*at += 17;
				v.push((c, u64::from_le_bytes(b[*at - 16..*at - 8].try_into().unwrap())));
				u64::from_le_bytes(b[*at - 8..*at].try_into().unwrap())
			}
			_ => 0,
		};
		v.push((c, n));
	}
}

impl Mod {
	// Reads all of it from the compiler's memory, OUT being at o
	fn read(b: &[u8], o: usize) -> Mod {
		let g = |a: usize| u32::from_le_bytes(b[a..a + 4].try_into().unwrap()) as usize;
		let list = |kind: usize, size: usize| {
			let (n, a) = (g(o + kind), g(o + kind + 4));
			(0..n).map(move |i| a + i * size)
		};
		let bytes = |a: usize, n: usize| b[a..a + n].to_vec();
		// 2 bytes each, but the low one says which of those we run
		let types = |a: usize, n: usize| (0..n).map(|i| b[a + i * 2]).collect();
		let name = |a: usize| String::from_utf8(bytes(g(a), g(a + 4))).unwrap();
		let max = |a: usize| (g(a) != 0).then(|| g(a + 4) as u32);
		Mod {
			code: bytes(g(o + 4), g(o)),
			// structs & arrays have other things there, but then it isn't run
			types: list(8, 40).filter(|t| g(t + 16) == 0).map(|t| (types(g(t + 4), g(t)), types(g(t + 12), g(t + 8)))).collect(),
			imports: list(16, 24).map(|i| (name(i), name(i + 8), g(i + 16) as u32, g(i + 20))).collect(),
			funcs: list(24, 16).map(|f| (g(f), g(f + 4) as u32)).collect(),
			tables: list(32, 16).map(|t| (g(t) as u8, g(t + 4) as u32, max(t + 8))).collect(),
			mems: list(40, 12).map(|m| (g(m) as u32, max(m + 4))).collect(),
			globals: list(48, 12).map(|x| (g(x) as u8, g(x + 4) != 0, if g(x + 8) == 0 { Vec::new() } else { init(b, &mut g(x + 8)) })).collect(),
			exports: list(56, 16).map(|e| (name(e), (g(e + 8) as u32, g(e + 12)))).collect(),
			elems: list(64, 28)
				.map(|e| {
					let mut at = g(e + 20);
					let items = (0..g(e + 12)).map(|_| if g(e + 16) != 0 { init(b, &mut at) } else { vec![(0xd2, uleb(b, &mut at) as u64)] }).collect();
					(g(e) as u32, g(e + 4), if g(e) == 0 { init(b, &mut g(e + 8)) } else { Vec::new() }, items)
				})
				.collect(),
			datas: list(72, 16)
				.map(|d| (g(d) != 0, if g(d) == 0 { init(b, &mut g(d + 4)) } else { Vec::new() }, bytes(g(d + 8), g(d + 12))))
				.collect(),
			scopes: list(80, 16).map(|s| g(s + 4) as u32).collect(),
			start: (g(o + 88) != 0).then(|| g(o + 92)),
			nimp: [0, 1, 2, 3].map(|i| g(o + 96 + i * 4)),
		}
	}
}

// What runs it

// As jit/x86.wa & jit/risc.wa have it
#[repr(C)]
#[derive(Default)]
struct Context {
	area: u64,
	stack: u64,
	end: u64,
	fend: u64,
	ftop: u64,
	heap: u64,
	funcs: u64,
	gslots: u64,
	insts: u64,
	ticks: u64,
	seen: u64,
	tables: u64,
	mems: u64,
	place: u32,
	fp: u32,
	inst: u32,
	_pad: u32,
	args: [u64; 3],
}

struct Inst {
	m: Mod,
	types: Vec<u32>,
	funcs: Vec<u32>,
	tables: Vec<u32>,
	mems: Vec<u32>,
	gslot: Vec<u32>,
	gbase: usize,
}

const HOST: u32 = !0;
const NUMBERS: u32 = 1 << 20;
const SLOTS: usize = 1 << 21;
const FRAMES: usize = 1 << 18;
const AREA: usize = 1 << 28;
// SAFETY: 4096 is a power of 2
const LAYOUT: std::alloc::Layout = unsafe { std::alloc::Layout::from_size_align_unchecked(AREA, 4096) };

unsafe extern "C" {
	fn mmap(a: *mut u8, n: usize, prot: i32, flags: i32, fd: i32, off: i64) -> *mut u8;
}

struct World {
	types: Vec<(Vec<u8>, Vec<u8>)>,
	// type, instance, place
	funcs: Vec<[u32; 3]>,
	// & their maximum
	tables: Vec<(Vec<u32>, Option<u32>, u8)>,
	mems: Vec<(Vec<u8>, Option<u32>)>,
	globals: Vec<(u8, bool)>,
	gslots: Vec<u64>,
	insts: Vec<Inst>,
	stack: Vec<u64>,
	frames: Vec<[u32; 3]>,
	nframes: usize,
	area: *mut u8,
	used: usize,
	ticks: Box<u64>,
	hard: bool,
	// how often each way out was taken
	outs: [usize; 8],
}

fn moved<T: Copy>(v: &mut Vec<T>, junk: T, n: usize, new: T) {
	let mut w = Vec::with_capacity(n);
	w.extend_from_slice(v);
	w.resize(n, new);
	v.fill(junk);
	*v = w;
}

impl Drop for World {
	fn drop(&mut self) {
		if machine::get().is_some() {
			unsafe { std::alloc::dealloc(self.area, LAYOUT) };
		}
	}
}

impl World {
	fn new(hard: bool) -> World {
		// readable, writable & executable, as it's only for tests. Private & our own, with nothing there till it's used
		let area = match machine::get() {
			Some(_) => unsafe { std::alloc::alloc_zeroed(LAYOUT) },
			None => unsafe { mmap(std::ptr::null_mut(), AREA, 7, 0x4022, -1, 0) },
		};
		assert!(area as isize != -1 && !area.is_null());
		World {
			types: Vec::new(),
			funcs: Vec::new(),
			tables: Vec::new(),
			mems: Vec::new(),
			globals: Vec::new(),
			gslots: Vec::new(),
			insts: Vec::new(),
			stack: vec![0; 64],
			frames: vec![[0; 3]; 4],
			nframes: 0,
			area,
			used: 16,
			ticks: Box::new(1),
			hard,
			outs: [0; 8],
		}
	}

	fn ty(&mut self, t: &(Vec<u8>, Vec<u8>)) -> u32 {
		self.types.iter().position(|x| x == t).unwrap_or_else(|| {
			self.types.push(t.clone());
			self.types.len() - 1
		}) as u32
	}

	// Calls func f with args. top is the first free slot
	fn call(&mut self, f: u32, args: &[u64], top: usize) -> Res<Vec<u64>> {
		let [ty, inst, at] = self.funcs[f as usize];
		let n = self.types[ty as usize].1.len();
		if inst == HOST {
			return Ok(vec![0; n]);
		}
		if self.stack.len() < top + args.len() + n {
			moved(&mut self.stack, 0xdead_beef_dead_beef, (top + args.len() + n) * 2, 0);
		}
		self.stack[top..top + args.len()].copy_from_slice(args);
		let depth = self.nframes;
		if self.frames.len() < depth + 2 {
			moved(&mut self.frames, [0xdeadbeef; 3], depth * 2 + 2, [0; 3]);
		}
		self.frames[depth] = [0, 0, HOST];
		self.nframes += 1;
		let r = self.run(at, top as u32, inst);
		self.nframes = depth;
		r.map(|_| self.stack[top..top + n].to_vec())
	}

	fn run(&mut self, place: u32, fp: u32, inst: u32) -> Res<()> {
		let mut x = Box::new(Context { place, fp, inst, ..Context::default() });
		loop {
			let addr = |v: &Vec<u32>| v.as_ptr() as u64;
			let tables: Vec<[u64; 2]> = self.tables.iter().map(|t| [t.0.as_ptr() as u64, t.0.len() as u64]).collect();
			let mems: Vec<[u64; 2]> = self.mems.iter().map(|m| [m.0.as_ptr() as u64, m.0.len() as u64]).collect();
			let insts: Vec<[u64; 16]> = (self.insts.iter().enumerate())
				.map(|(i, n)| {
					let mut r = [0xdead_0000_0000_0000; 16];
					let m = n.mems.first().map_or([0; 2], |m| mems[*m as usize]);
					r[..8].copy_from_slice(&[i as u64, m[0], m[1], addr(&n.types), addr(&n.funcs), addr(&n.tables), addr(&n.mems), addr(&n.gslot)]);
					r[9] = unsafe { self.gslots.as_ptr().add(n.gbase) } as u64;
					r
				})
				.collect();
			let frames = self.frames.as_ptr() as u64;
			*x = Context {
				area: self.area as u64,
				stack: self.stack.as_ptr() as u64,
				end: self.stack.as_ptr_range().end as u64,
				fend: frames + (self.frames.len() as u64 - 1) * 12,
				ftop: frames + self.nframes as u64 * 12,
				heap: 0,
				funcs: self.funcs.as_ptr() as u64,
				gslots: self.gslots.as_ptr() as u64,
				insts: insts.as_ptr() as u64,
				ticks: &*self.ticks as *const u64 as u64,
				// never what the counter is when it's hard
				seen: if self.hard { 0 } else { *self.ticks },
				tables: tables.as_ptr() as u64,
				mems: mems.as_ptr() as u64,
				..*x
			};
			// SAFETY: every module's code starts with the same way in, & the first one is at 16
			let enter = unsafe { self.area.add(16) };
			let out = match machine::get() {
				Some(m) => m.call(enter, &raw mut *x as *mut u8),
				None => unsafe {
					let enter: extern "sysv64" fn(*mut Context) -> u32 = std::mem::transmute(enter);
					enter(&mut *x)
				},
			};
			self.nframes = ((x.ftop - frames) / 12) as usize;
			self.outs[(out & 7) as usize] += 1;
			match out & 0xff {
				1 => {
					self.nframes -= 1;
					let [place, fp, inst] = self.frames[self.nframes];
					if inst == HOST {
						return Ok(());
					}
					// only what isn't compiled is left to us
					panic!("return to {place:x} {fp} {inst}");
				}
				// the host's funcs do nothing & give nothing
				2 => assert!(x.args[0] >= NUMBERS as u64 && x.args[0] < NUMBERS as u64 + self.funcs.len() as u64, "host func {:x}", x.args[0]),
				3 => {}
				4 => {
					let at = unsafe { *(self.area.add((x.place & !(1 << 31)) as usize - 4) as *const u32) };
					let need = x.fp as usize + self.insts[x.inst as usize].m.scopes[at as usize] as usize;
					if need > SLOTS || self.nframes + 2 > FRAMES {
						return Err(Bad::Trap("call stack exhausted".into()));
					}
					if need > self.stack.len() {
						moved(&mut self.stack, 0xdead_beef_dead_beef, (need * 3 / 2).min(SLOTS), 0xbad);
					}
					if self.nframes + 2 > self.frames.len() {
						moved(&mut self.frames, [0xdeadbeef; 3], ((self.nframes + 2) * 3 / 2).min(FRAMES), [0; 3]);
					}
				}
				5 => {
					let m = &mut self.mems[x.args[0] as usize];
					let had = m.0.len() / PAGE;
					let to = had + x.args[1] as usize;
					let ok = to <= m.1.unwrap_or(65536).min(65536) as usize;
					if ok {
						moved(&mut m.0, 0xdb, to * PAGE, 0);
					}
					self.stack[x.fp as usize + x.args[2] as usize] = if ok { had as u64 } else { u32::MAX as u64 };
				}
				6 => {
					let k = ["unreachable", "integer divide by zero", "integer overflow", "invalid conversion to integer", "out of bounds memory access"];
					let k2 = ["out of bounds table access", "", "undefined element", "uninitialized element", "indirect call type mismatch"];
					let k = k.iter().chain(&k2).nth((out >> 8) as usize).unwrap();
					return Err(Bad::Trap(k.to_string()));
				}
				_ => panic!("left with {out:x}"),
			}
			// a loop that goes round a million times needs it only now & then
			let n: usize = self.outs.iter().sum();
			if self.hard && (n < 10000 || n % 64 == 0) {
				let (n, f) = (self.stack.len(), self.frames.len());
				// moving a stack this large each time takes too long
				if n < 1 << 16 {
					moved(&mut self.stack, 0xdead_beef_dead_beef, n, 0);
					moved(&mut self.frames, [0xdeadbeef; 3], f, [0; 3]);
					for m in &mut self.mems {
						let n = m.0.len();
						if n < 1 << 20 {
							moved(&mut m.0, 0xdb, n, 0);
						}
					}
				}
			}
		}
	}

	fn work(&self, i: &Init, inst: &Inst) -> u64 {
		let mut s = Vec::new();
		for &(c, n) in i {
			let v = match c {
				0x23 => self.gslots[inst.gslot[n as usize] as usize],
				0xd0 => 0,
				0xd2 => inst.funcs[n as usize] as u64 + 1,
				0x41 => n as u32 as u64,
				0x42..=0x44 | 0xfd => n,
				_ => {
					let (y, x) = (s.pop().unwrap(), s.pop().unwrap());
					let v = [u64::wrapping_add, u64::wrapping_sub, u64::wrapping_mul][(c as usize - 0x6a) % 9](x, y);
					// i64's come 18 after
					if c < 0x7c { v as u32 as u64 } else { v }
				}
			};
			s.push(v);
		}
		s.pop().unwrap()
	}

	// what's exported comes as its kind & number
	fn instantiate(&mut self, m: Mod, ext: &[(u32, usize)]) -> Res<usize> {
		let me = self.insts.len();
		let link = |ok: bool, w: &str| if ok { Ok(()) } else { Err(Bad::Link(format!("incompatible import type: {w}"))) };
		let mut n = Inst { types: Vec::new(), funcs: vec![], tables: vec![], mems: vec![], gslot: vec![], gbase: 0, m };
		n.types = n.m.types.iter().map(|t| self.ty(t)).collect();
		for ((_, _, k, i), &(have, x)) in n.m.imports.iter().zip(ext) {
			link(*k == have, "kind")?;
			let fits = |min: u32, max: Option<u32>, len: usize, has: Option<u32>| len >= min as usize && max.is_none_or(|m| has.is_some_and(|h| h <= m));
			match k {
				0 => {
					link(self.funcs[x][0] == n.types[n.m.funcs[*i].0], "func")?;
					n.funcs.push(x as u32);
				}
				1 => {
					let (t, min, max) = n.m.tables[*i];
					link(self.tables[x].2 == t && fits(min, max, self.tables[x].0.len(), self.tables[x].1), "table")?;
					n.tables.push(x as u32);
				}
				2 => {
					let (min, max) = n.m.mems[*i];
					link(fits(min, max, self.mems[x].0.len() / PAGE, self.mems[x].1), "memory")?;
					n.mems.push(x as u32);
				}
				_ => {
					let g = &n.m.globals[*i];
					link(self.globals[x] == (g.0, g.1), "global")?;
					n.gslot.push(x as u32);
				}
			}
		}
		// code goes in the area where the compiler was told it would
		let to = unsafe { self.area.add(self.used) };
		match machine::get() {
			Some(m) => m.code(n.m.code.as_ptr(), to, n.m.code.len()),
			None => unsafe { std::ptr::copy_nonoverlapping(n.m.code.as_ptr(), to, n.m.code.len()) },
		}
		if let Ok(f) = std::env::var("JITDUMP") {
			std::fs::write(f, &n.m.code).unwrap();
		}
		self.used = (self.used + n.m.code.len()).next_multiple_of(16);
		for f in &n.m.funcs[n.m.nimp[0]..] {
			n.funcs.push(self.funcs.len() as u32);
			self.funcs.push([n.types[f.0], me as u32, f.1]);
		}
		for t in &n.m.tables[n.m.nimp[1]..] {
			n.tables.push(self.tables.len() as u32);
			self.tables.push((vec![0; t.1 as usize], t.2, t.0));
		}
		for t in &n.m.mems[n.m.nimp[2]..] {
			n.mems.push(self.mems.len() as u32);
			self.mems.push((vec![0; t.0 as usize * PAGE], t.1));
		}
		n.gbase = self.gslots.len();
		for i in n.m.nimp[3]..n.m.globals.len() {
			let g = &n.m.globals[i];
			let v = self.work(&g.2, &n);
			n.gslot.push(self.gslots.len() as u32);
			if g.0 == V128 {
				// only constants are done
				self.gslots.push(g.2[0].1);
			}
			self.gslots.push(v);
			self.globals.push((g.0, g.1));
		}
		let mut late = Ok(());
		for (mode, t, at, items) in &n.m.elems {
			if *mode == 0 && late.is_ok() {
				let at = self.work(at, &n) as u32 as usize;
				let v: Vec<u32> = items.iter().map(|i| self.work(i, &n) as u32).collect();
				match self.tables[n.tables[*t] as usize].0.get_mut(at..at + v.len()) {
					Some(t) => t.copy_from_slice(&v),
					None => late = Err(Bad::Trap("out of bounds table access".into())),
				}
			}
		}
		for (passive, at, b) in &n.m.datas {
			if !passive && late.is_ok() {
				let at = self.work(at, &n) as u32 as usize;
				match self.mems[n.mems[0] as usize].0.get_mut(at..at + b.len()) {
					Some(t) => t.copy_from_slice(b),
					None => late = Err(Bad::Trap("out of bounds memory access".into())),
				}
			}
		}
		let start = n.m.start.map(|f| n.funcs[f]);
		self.insts.push(n);
		// its funcs may be in a table already, so it stays
		late?;
		if let Some(f) = start {
			self.call(f, &[], 0)?;
		}
		Ok(me)
	}

	fn export(&self, i: usize, name: &str) -> Option<(u32, usize)> {
		let n = &self.insts[i];
		n.m.exports.get(name).map(|&(k, x)| (k, [&n.funcs, &n.tables, &n.mems, &n.gslot][k as usize][x] as usize))
	}
}

// The compiler: on the interpreter, or on itself
enum Jit {
	Ours(Store<()>, Instance),
	Itself(World, usize),
}

impl Jit {
	fn call(&mut self, f: &str, args: &[u64]) -> Result<u64, ()> {
		match self {
			Jit::Ours(s, i) => {
				let f = i.get_func(&*s, f).unwrap();
				f.call(s, args).map(|v| v[0]).map_err(|e| if !format!("{e}").contains("unreachable") { panic!("the compiler: {e:?}") })
			}
			Jit::Itself(w, i) => {
				let f = w.export(*i, f).unwrap().1 as u32;
				w.call(f, args, 0).map(|v| v[0]).map_err(|e| if !matches!(&e, Bad::Trap(t) if t == "unreachable") { panic!("the compiler: {e:?}") })
			}
		}
	}
	fn global(&mut self, n: &str) -> usize {
		match self {
			Jit::Ours(s, i) => match i.get_export(&*s, n) {
				Some(Extern::Global(g)) => g.get(&*s).1[0] as u32 as usize,
				_ => panic!(),
			},
			Jit::Itself(w, i) => w.gslots[w.export(*i, n).unwrap().1] as u32 as usize,
		}
	}
	fn memory(&mut self) -> &mut [u8] {
		match self {
			Jit::Ours(s, i) => i.get_memory(&*s, "memory").unwrap().data_and_store_mut(s).0,
			Jit::Itself(w, i) => &mut w.mems[w.insts[*i].mems[0] as usize].0,
		}
	}
	fn compile(&mut self, b: &[u8], base: usize) -> Res<Mod> {
		let at = self.call("room", &[b.len() as u64]).unwrap();
		self.memory()[at as usize..][..b.len()].copy_from_slice(b);
		match self.call("compile", &[at, b.len() as u64, base as u64]) {
			Ok(_) if self.global("extra") != 0 => Err(Bad::Extra),
			Ok(o) => Ok(Mod::read(self.memory(), o as u32 as usize)),
			Err(()) if self.global("bad") == 2 => Err(Bad::Todo),
			Err(()) => {
				assert!(self.global("bad") == 1, "the compiler hit unreachable by itself");
				let (e, p) = (self.global("err"), self.global("at"));
				let t = self.memory()[e..].split(|c| *c == 0).next().unwrap();
				let t = String::from_utf8(t.to_vec()).unwrap();
				Err(Bad::Invalid(format!("{t} (at offset 0x{:x})", p as i64 - at as i64)))
			}
		}
	}
}

// The tests

#[derive(Default)]
struct Test {
	insts: BTreeMap<String, Option<usize>>,
	names: BTreeMap<String, Option<usize>>,
	last: Option<usize>,
}

// What came of a test. Skip is for what the compiler doesn't do yet, & what needs a module it couldn't do
enum Is {
	Good,
	// nothing for us to test
	None,
	Skip,
	Bad(String),
}

fn same(want: &str, w: u32, got: u64) -> bool {
	let (top, sign) = if w == 32 { (0x7fc00000, 31) } else { (0x7ff8000000000000, 63) };
	let got = got & (!0 >> (64 - w));
	match want {
		"nan:canonical" => got & !(1 << sign) == top,
		"nan:arithmetic" => got & top == top,
		_ => want.parse::<u64>().unwrap_or_else(|_| want.parse::<i64>().unwrap() as u64) & (!0 >> (64 - w)) == got,
	}
}
// a ref of the host's
fn host(v: &str) -> u64 {
	if v == "null" { 0 } else { v.parse::<u64>().unwrap() + 1 }
}

impl Test {
	fn module(&self, dir: &Path, c: &Json, j: &mut Jit, base: usize) -> Res<Mod> {
		let f = dir.join(c.get("filename").text());
		let mut b = std::fs::read(&f).unwrap();
		if c.get("module_type").text() == "text" {
			b = std::process::Command::new("wasm-tools").arg("parse").arg(&f).output().unwrap().stdout;
		}
		j.compile(&b, base)
	}
	fn instance(&self, m: Mod, w: &mut World) -> Res<usize> {
		let mut ext = Vec::new();
		for (m, n, ..) in &m.imports {
			let i = match self.insts.get(m) {
				Some(None) => return Err(Bad::Todo),
				Some(Some(i)) => *i,
				None => return Err(Bad::Link(format!("unknown import {m}"))),
			};
			ext.push(w.export(i, n).ok_or_else(|| Bad::Link(format!("unknown import {m}.{n}")))?);
		}
		w.instantiate(m, &ext)
	}
	fn action(&self, a: &Json, w: &mut World) -> Res<(Vec<u8>, Vec<u64>)> {
		let i = match a.get("module").text() {
			"" => self.last,
			m => self.names.get(m).copied().flatten(),
		};
		let i = i.ok_or(Bad::Todo)?;
		match w.export(i, a.get("field").text()) {
			Some((0, f)) => {
				// junk where the top half of a slot can be anything
				let arg = |v: &Json| match v.get("type").text() {
					"i32" | "f32" => v.get("value").num() as u32 as u64 | 0xbad_f00d << 32,
					"i64" | "f64" => v.get("value").num(),
					_ => host(v.get("value").text()),
				};
				let args: Vec<u64> = a.get("args").list().iter().map(arg).collect();
				let t = w.types[w.funcs[f][0] as usize].1.clone();
				Ok((t, w.call(f as u32, &args, 0)?))
			}
			Some((3, g)) => Ok((vec![w.globals[g].0], vec![w.gslots[g]])),
			e => panic!("no {:?}: {e:?}", a.get("field")),
		}
	}
	fn command(&mut self, dir: &Path, c: &Json, j: &mut Jit, w: &mut World) -> Is {
		let kind = c.get("type").text();
		let r = match kind {
			"module" => {
				let r = self.module(dir, c, j, w.used).and_then(|m| self.instance(m, w));
				if let Err(Bad::Todo | Bad::Extra) = r {
					// it could have changed what others share with it
					self.names.clear();
					self.insts.iter_mut().filter(|i| i.0 != "spectest").for_each(|i| *i.1 = None);
				}
				self.last = r.as_ref().ok().copied();
				self.names.insert(c.get("name").text().into(), self.last);
				r.map(|_| ())
			}
			"register" => {
				let i = match c.get("name").text() {
					"" => self.last,
					n => self.names.get(n).copied().flatten(),
				};
				self.insts.insert(c.get("as").text().into(), i);
				Ok(())
			}
			"action" => self.action(c.get("action"), w).map(|_| ()),
			"assert_return" => self.action(c.get("action"), w).and_then(|(t, v)| {
				for ((want, t), v) in c.get("expected").list().iter().zip(&t).zip(&v) {
					let x = want.get("value").text();
					let ok = match *t {
						I32 | F32 => same(x, 32, *v),
						I64 | F64 => same(x, 64, *v),
						_ if want.get("type").text() == "refnull" => *v == 0,
						FUNCREF if x != "null" => *v != 0,
						_ => host(x) == *v,
					};
					if !ok {
						return Err(Bad::Invalid(format!("got {v:x}, want {want:?}")));
					}
				}
				Ok(())
			}),
			"assert_trap" | "assert_exhaustion" | "assert_uninstantiable" => {
				let r = match c.get("filename").text() {
					"" => self.action(c.get("action"), w).map(|_| ()),
					_ => self.module(dir, c, j, w.used).and_then(|m| self.instance(m, w)).map(|_| ()),
				};
				let text = c.get("text").text();
				match r {
					Err(Bad::Trap(t)) if text.contains(&t) || t.contains(text) => Ok(()),
					Ok(()) => Err(Bad::Invalid("no trap".into())),
					e => e,
				}
			}
			"assert_invalid" | "assert_malformed" => {
				if c.get("module_type").text() == "text" {
					return Is::None;
				}
				match self.module(dir, c, j, w.used) {
					Err(Bad::Invalid(_)) => Ok(()),
					Ok(_) | Err(Bad::Extra) => Err(Bad::Invalid(format!("is fine, but want {}", c.get("text").text()))),
					Err(e) => Err(e),
				}
			}
			"assert_unlinkable" => match self.module(dir, c, j, w.used).and_then(|m| self.instance(m, w)) {
				Err(Bad::Link(_)) => Ok(()),
				Ok(_) => Err(Bad::Invalid("links".into())),
				Err(e) => Err(e),
			},
			_ => Err(Bad::Todo),
		};
		match r {
			Ok(()) => Is::Good,
			Err(Bad::Todo | Bad::Extra) => Is::Skip,
			Err(e) => Is::Bad(format!("{e:?}")),
		}
	}
}

// Whether the compiler & the interpreter agree that b is fine or bad. None when it has what isn't done yet
fn agree(j: &mut Jit, e: &Engine, b: &[u8]) -> Option<(bool, bool)> {
	let ours = match j.compile(b, 16) {
		Err(Bad::Todo) => return None,
		Err(Bad::Extra) => Ok(()),
		r => r.map(|_| ()),
	};
	let theirs = Module::new(e, b).map(|_| ());
	let same = ours.is_ok() == theirs.is_ok();
	if !same {
		println!("differs: compiler {ours:?}, interp {theirs:?}");
		std::fs::write(std::env::temp_dir().join("jit-differs.wasm"), b).unwrap();
	}
	Some((same, theirs.is_ok()))
}

// Compiles b, & copies of it with a few bytes changed. Gives how many agree, don't, aren't done yet, & were fine
fn damage(j: &mut Jit, e: &Engine, b: &[u8], times: usize) -> [usize; 4] {
	let mut n = [0; 4];
	let mut r = 0x9e3779b97f4a7c15u64;
	let mut rand = |m: usize| {
		r ^= r << 13;
		r ^= r >> 7;
		r ^= r << 17;
		(r >> 8) as usize % m
	};
	for i in 0..times {
		let mut c = b.to_vec();
		for _ in 0..i.min(1 + i % 3) {
			let at = 8 + rand(c.len() - 8);
			c[at] = match rand(3) {
				0 => rand(256) as u8,
				1 => c[at] ^ 1 << rand(8),
				_ => c[8 + rand(c.len() - 8)],
			};
		}
		match agree(j, e, &c) {
			Some((same, fine)) => {
				n[!same as usize] += 1;
				n[3] += fine as usize;
			}
			None => n[2] += 1,
		}
	}
	n
}

fn main() {
	let mut args: Vec<String> = std::env::args().skip(1).collect();
	let mut flag = |f: &str| {
		let n = args.len();
		args.retain(|a| a != f);
		args.len() < n
	};
	let (itself, hard) = (flag("-s"), flag("-h"));
	if let Some(i) = args.iter().position(|a| a == "-c") {
		machine::start(&args[i + 1]);
		args.drain(i..i + 2);
	}
	let wasm = std::fs::read(&args[0]).unwrap();
	let e = Engine::new();
	let mut s = Store::new(&e, ());
	let i = Instance::new(&mut s, &Module::new(&e, &wasm).unwrap(), &[]).unwrap();
	let mut j = Jit::Ours(s, i);
	if itself {
		let mut w = World::new(false);
		let m = j.compile(&wasm, w.used).unwrap_or_else(|e| panic!("the compiler can't compile itself: {e:?}"));
		let code = m.code.clone();
		let i = w.instantiate(m, &[]).unwrap();
		j = Jit::Itself(w, i);
		let m = j.compile(&wasm, 16).unwrap();
		assert!(m.code == code, "the compiler gives other code when it's compiled by itself");
		println!("the compiler compiled itself, to {} bytes, & then gave the same", code.len());
	}
	if args[1..].iter().any(|a| a.ends_with(".wasm")) {
		let mut bad = 0;
		for f in &args[1..] {
			let b = std::fs::read(f).unwrap();
			let t = std::time::Instant::now();
			let r = j.compile(&b, 16).map(|m| m.code.len());
			let t = t.elapsed();
			// no use in damaging what has nothing in it or isn't done yet
			if b.len() <= 8 || matches!(r, Err(Bad::Todo)) {
				continue;
			}
			// large ones take longer
			let n = damage(&mut j, &e, &b, (20_000_000 / (b.len() + 2000)).min(20000));
			println!("{f}: {} bytes, {r:?} of code in {t:?}. Damaged: {} agree, {} differ, {} not done, {} fine", b.len(), n[0], n[1], n[2], n[3]);
			bad += n[1];
		}
		std::process::exit((bad > 0) as i32);
	}
	let (mut good, mut bad, mut skip) = (0, 0, 0);
	let mut outs = [0; 8];
	for f in &args[1..] {
		let text = std::fs::read(f).unwrap();
		let json = Parse(&text, 0).value();
		let mut w = World::new(hard);
		let mut t = Test::default();
		let spec = std::fs::read(Path::new(&args[0]).with_file_name("spectest.wasm")).unwrap();
		let m = j.compile(&spec, w.used).unwrap_or_else(|e| panic!("spectest: {e:?}"));
		let i = w.instantiate(m, &[]).unwrap();
		t.insts.insert("spectest".into(), Some(i));
		// so that calls to the host are made too
		for f in 0..w.funcs.len() {
			w.funcs[f][1] = HOST;
			// its number for the host, & not the one here
			w.funcs[f][2] = NUMBERS + f as u32;
		}
		for c in json.get("commands").list() {
			let line = c.get("line").text();
			let name = Path::new(f).file_stem().unwrap().to_str().unwrap();
			match t.command(Path::new(f).parent().unwrap(), c, &mut j, &mut w) {
				Is::Good => good += 1,
				Is::None => {}
				Is::Skip => skip += 1,
				Is::Bad(e) => {
					bad += 1;
					println!("{name}:{line}: {}: {e}", c.get("type").text());
				}
			}
		}
		outs.iter_mut().zip(w.outs).for_each(|(a, b)| *a += b);
		// the code area goes when we end
	}
	println!("{good} passed, {bad} failed, {skip} not done yet");
	println!("left compiled code {} times for the host, {} ticks, {} stack, {} memory, {} traps", outs[2], outs[3], outs[4], outs[5], outs[6]);
	std::process::exit((bad > 0) as i32);
}
