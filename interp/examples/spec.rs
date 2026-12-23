// Runs the wasm spec's tests, as `wasm-tools json-from-wast --wasm-dir DIR -o DIR/NAME.json NAME.wast` writes them. See test.sh
//   spec [-c CPU] [-j JIT.wasm] [-s] [-m N] [-h] FILE.json ..
// -j has what the compiler in jit/ can do run as compiled code. With -s the compiler is compiled too
// -c arm or -c riscv runs compiled code in QEMU, see jit/qemu/machine.rs. JIT.wasm has to be for that CPU
// -m leaves some funcs to the interpreter. N picks which: another N, others. Without -j the rest run as compiled ones do, but on
//    a second copy of the interpreter. Compiled code can't tell those from its own, so there's never both
// -h makes it hard: every check for a tick stops, & what can move does then
use interp::*;
use native::{Bad, Jit, machine};
use std::collections::BTreeMap;
use std::path::Path;

mod native;

#[derive(Debug, Clone)]
enum Json {
	Null,
	Text(String),
	List(Vec<Json>),
	Map(BTreeMap<String, Json>),
}

struct Parse<'a>(&'a [u8], usize);

impl Parse<'_> {
	fn skip(&mut self) -> u8 {
		while matches!(self.0[self.1], b' ' | b'\n' | b',' | b':' | b'\t') {
			self.1 += 1;
		}
		self.0[self.1]
	}
	fn text(&mut self) -> String {
		let mut b = Vec::new();
		self.1 += 1;
		loop {
			let c = self.0[self.1];
			self.1 += 1;
			match c {
				b'"' => return String::from_utf8(b).unwrap(),
				b'\\' => {
					let c = self.0[self.1];
					self.1 += 1;
					match c {
						b'n' => b.push(b'\n'),
						b't' => b.push(b'\t'),
						b'r' => b.push(b'\r'),
						b'b' => b.push(8),
						b'f' => b.push(12),
						b'u' => {
							let mut hex = || {
								let h = std::str::from_utf8(&self.0[self.1..self.1 + 4]).unwrap();
								self.1 += 4;
								u32::from_str_radix(h, 16).unwrap()
							};
							let mut n = hex();
							if n >> 10 == 0x36 {
								self.1 += 2;
								let h = std::str::from_utf8(&self.0[self.1..self.1 + 4]).unwrap();
								self.1 += 4;
								n = 0x10000 + ((n & 0x3ff) << 10) + (u32::from_str_radix(h, 16).unwrap() & 0x3ff);
							}
							b.extend(char::from_u32(n).unwrap().to_string().bytes());
						}
						c => b.push(c),
					}
				}
				c => b.push(c),
			}
		}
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
				let s = std::str::from_utf8(&self.0[from..self.1]).unwrap();
				if s == "null" { Json::Null } else { Json::Text(s.into()) }
			}
		}
	}
}

impl Json {
	fn get(&self, k: &str) -> &Json {
		match self {
			Json::Map(m) => m.get(k).unwrap_or(&Json::Null),
			_ => &Json::Null,
		}
	}
	fn text(&self) -> &str {
		if let Json::Text(s) = self { s } else { "" }
	}
	fn list(&self) -> &[Json] {
		if let Json::List(v) = self { v } else { &[] }
	}
}

#[derive(Default)]
struct Test {
	engine: Engine,
	store: Option<Store<()>>,
	insts: BTreeMap<String, Instance>,
	defs: BTreeMap<String, Module>,
	names: BTreeMap<String, Instance>,
	spec: BTreeMap<String, Extern>,
	last: Option<Instance>,
	jit: Option<Jit>,
	mix: Option<u64>,
	hard: bool,
	seen: Seen,
}

#[derive(Default)]
struct Seen {
	modules: u64,
	compiled: usize,
	// modules only one of the compiler & interpreter refuses
	differ: usize,
}

// how many bits a type of lanes or numbers has
fn bits(t: &str) -> u32 {
	match t {
		"i8" => 8,
		"i16" => 16,
		"i32" | "f32" => 32,
		_ => 64,
	}
}

fn slots(v: u128) -> [u64; 2] {
	[v as u64, (v >> 64) as u64]
}

impl Test {
	fn load(&mut self, b: &[u8]) -> Result<Module> {
		self.seen.modules += 1;
		let (n, mix) = (self.seen.modules, self.mix);
		// whether func i of module n is compiled
		let pick = |i: usize| mix.is_none_or(|m| ((m + 1) * 1_000_003 + n * 7919 + i as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15) >> 40 & 1 != 0);
		let ours = Module::new(&self.engine, b);
		match self.jit.as_mut().map(|j| j.compile(b)) {
			Some(Ok(mut c)) if ours.is_ok() => {
				self.seen.compiled += 1;
				c.starts.iter_mut().enumerate().filter(|(i, _)| !pick(*i)).for_each(|(_, s)| *s = 0);
				// SAFETY: it's of this module, & the code stays till we end
				unsafe { Module::compiled(&self.engine, b, c) }
			}
			Some(Err(Bad::Invalid(_))) if ours.is_err() => ours,
			None if mix.is_some() => Module::mixed(&self.engine, b, &pick),
			None | Some(Err(Bad::Todo)) => ours,
			Some(r) => {
				self.seen.differ += 1;
				println!("the compiler gives {:?}, interp {:?}", r.map(|_| ()), ours.as_ref().map(|_| ()));
				ours
			}
		}
	}

	fn arg(&mut self, a: &Json) -> Vec<u64> {
		let v = a.get("value");
		match a.get("type").text() {
			"v128" => {
				let n = bits(a.get("lane_type").text());
				let all = v.list().iter().enumerate().fold(0u128, |r, (i, l)| {
					let l = l.text();
					let l = l.parse::<u64>().unwrap_or_else(|_| l.parse::<i64>().unwrap() as u64);
					r | (l as u128 & (!0u128 >> (128 - n))) << (i as u32 * n)
				});
				slots(all).to_vec()
			}
			"i32" | "f32" => vec![v.text().parse::<i64>().unwrap() as u32 as u64],
			"i64" | "f64" => vec![v.text().parse::<u64>().unwrap_or_else(|_| v.text().parse::<i64>().unwrap() as u64)],
			_ if v.text() == "null" || v.text().is_empty() => vec![0],
			_ => vec![self.store.as_mut().unwrap().host_ref(v.text().parse().unwrap()).unwrap()],
		}
	}

	// Whether got, of width w bits, is what's wanted, which may be a kind of NaN
	fn same(want: &str, w: u32, got: u64) -> bool {
		let (top, mant) = if w == 32 { (0x7fc00000, 31) } else { (0x7ff8000000000000, 63) };
		match want {
			"nan:canonical" => got & !(1 << mant) == top,
			"nan:arithmetic" => got & top == top,
			_ => {
				let n = want.parse::<u64>().unwrap_or_else(|_| want.parse::<i64>().unwrap() as u64);
				n & (!0 >> (64 - w)) == got & (!0 >> (64 - w))
			}
		}
	}

	fn matches(&self, want: &Json, ty: ValType, got: &[u64]) -> bool {
		let v = want.get("value");
		match want.get("type").text() {
			"either" => want.get("values").list().iter().any(|w| self.matches(w, ty, got)),
			"v128" => {
				let n = bits(want.get("lane_type").text());
				let all = got[0] as u128 | (got[1] as u128) << 64;
				v.list().iter().enumerate().all(|(i, l)| Self::same(l.text(), n, (all >> (i as u32 * n)) as u64 & (!0 >> (64 - n))))
			}
			t @ ("i32" | "f32" | "i64" | "f64") => Self::same(v.text(), bits(t), if bits(t) == 32 { got[0] as u32 as u64 } else { got[0] }),
			t => {
				let r = self.store.as_ref().unwrap().look(ty, got[0]);
				if v.text() == "null" || t.starts_with("null") || t == "refnull" {
					return r == Ref::Null;
				}
				match t {
					"i31ref" => matches!(r, Ref::I31(_)),
					"structref" => r == Ref::Struct,
					"arrayref" => r == Ref::Array,
					"funcref" => r == Ref::Func,
					"exnref" => r == Ref::Exn,
					"eqref" => matches!(r, Ref::I31(_) | Ref::Struct | Ref::Array),
					_ if v.text().is_empty() => r != Ref::Null,
					_ => r == Ref::Host(v.text().parse().unwrap()),
				}
			}
		}
	}

	fn action(&mut self, a: &Json) -> Result<(Vec<ValType>, Vec<u64>)> {
		let i = match a.get("module").text() {
			"" => self.last.unwrap(),
			m => self.names[m],
		};
		let args: Vec<u64> = a.get("args").list().iter().flat_map(|v| self.arg(v)).collect();
		let s = self.store.as_mut().unwrap();
		match i.get_export(&*s, a.get("field").text()) {
			Some(Extern::Func(f)) => {
				let t = f.ty(&*s).1;
				Ok((t, f.call(s, &args)?))
			}
			Some(Extern::Global(g)) => {
				let (t, v) = g.get(&*s);
				Ok((vec![t], v.to_vec()))
			}
			_ => bail!("no export {:?}", a.get("field")),
		}
	}

	fn instance(&mut self, m: &Module) -> Result<Instance> {
		let s = self.store.as_mut().unwrap();
		let mut ext = Vec::new();
		for (m, n) in m.imports() {
			let e = if m == "spectest" { self.spec.get(n).copied() } else { self.insts.get(m).and_then(|i| i.get_export(&*s, n)) };
			match e {
				Some(e) => ext.push(e),
				None => bail!("unknown import {m}.{n}"),
			}
		}
		Instance::new(s, m, &ext)
	}

	fn setup(&mut self) {
		let mut l = Linker::<()>::new(&self.engine);
		let m = "spectest";
		l.func_wrap(m, "print", || ()).unwrap();
		l.func_wrap(m, "print_i32", |_: i32| ()).unwrap();
		l.func_wrap(m, "print_i64", |_: i64| ()).unwrap();
		l.func_wrap(m, "print_f32", |_: f32| ()).unwrap();
		l.func_wrap(m, "print_f64", |_: f64| ()).unwrap();
		l.func_wrap(m, "print_i32_f32", |_: i32, _: f32| ()).unwrap();
		l.func_wrap(m, "print_f64_f64", |_: f64, _: f64| ()).unwrap();
		let mut s = Store::new(&self.engine, ());
		s.mix().hard = self.hard;
		for n in ["print", "print_i32", "print_i64", "print_f32", "print_f64", "print_i32_f32", "print_f64_f64"] {
			self.spec.insert(n.into(), l.get(&mut s, m, n).unwrap());
		}
		for (n, t, v) in [
			("global_i32", ValType::I32, 666),
			("global_i64", ValType::I64, 666),
			("global_f32", ValType::F32, 666.6f32.to_bits() as u64),
			("global_f64", ValType::F64, 666.6f64.to_bits()),
		] {
			self.spec.insert(n.into(), Extern::Global(Global::new(&mut s, t, false, v)));
		}
		self.spec.insert("memory".into(), Extern::Memory(Memory::new(&mut s, 1, Some(2)).unwrap()));
		for (n, wide) in [("table", false), ("table64", true)] {
			let t = Table::new(&mut s, ValType::Ref(true, Heap::Func), wide, 10, Some(20)).unwrap();
			self.spec.insert(n.into(), Extern::Table(t));
		}
		self.store = Some(s);
	}

	// None when it's as it should be
	fn command(&mut self, dir: &Path, c: &Json) -> Option<String> {
		let module = |t: &mut Test| {
			let f = dir.join(c.get("filename").text());
			let mut b = std::fs::read(&f).unwrap();
			// a module the test has as text
			if c.get("module_type").text() == "text" {
				b = std::process::Command::new("wasm-tools").arg("parse").arg(&f).output().unwrap().stdout;
			}
			t.load(&b)
		};
		match c.get("type").text() {
			"module" | "module_definition" | "module_instance" => {
				let kind = c.get("type").text();
				let name = c.get("name").text().to_string();
				let m = if kind == "module_instance" {
					self.defs[c.get("module").text()].clone()
				} else {
					match module(self) {
						Ok(m) => m,
						Err(e) => return Some(format!("{e}")),
					}
				};
				if kind == "module_definition" {
					self.defs.insert(name.clone(), m.clone());
					self.defs.insert(String::new(), m);
					return None;
				}
				self.defs.insert(name.clone(), m.clone());
				let name = if kind == "module_instance" { c.get("instance").text().to_string() } else { name };
				match self.instance(&m) {
					Ok(i) => {
						self.last = Some(i);
						self.names.insert(name, i);
						None
					}
					Err(e) => Some(format!("{e:?}")),
				}
			}
			"register" => {
				let i = match c.get("name").text() {
					"" => self.last.unwrap(),
					n => self.names[n],
				};
				self.insts.insert(c.get("as").text().into(), i);
				None
			}
			"action" => self.action(c.get("action")).err().map(|e| format!("{e:?}")),
			"assert_return" => match self.action(c.get("action")) {
				Err(e) => Some(format!("{e:?}")),
				Ok((t, v)) => {
					let mut at = 0;
					for (w, t) in c.get("expected").list().iter().zip(&t) {
						if !self.matches(w, *t, &v[at..]) {
							return Some(format!("got {v:x?}, want {:?}", c.get("expected")));
						}
						at += if *t == ValType::V128 { 2 } else { 1 };
					}
					None
				}
			},
			k @ ("assert_trap" | "assert_exhaustion" | "assert_exception") => {
				let r = match c.get("filename").text() {
					"" => self.action(c.get("action")).map(|_| ()),
					_ => module(self).and_then(|m| self.instance(&m)).map(|_| ()),
				};
				let text = c.get("text").text();
				match r {
					Ok(()) => Some("no trap".into()),
					Err(e) if k == "assert_exception" => (!e.is::<Thrown>()).then(|| format!("{e:?}")),
					Err(e) => {
						let e = format!("{e}");
						let ours = e.strip_prefix("wasm trap: ").unwrap_or(&e);
						// some say which null, & so on
						let ok = e.starts_with("wasm trap") && (text.contains(ours) || ours.contains(text) || text.starts_with("null") && ours.starts_with("null"));
						(!ok).then(|| format!("{e}, not {text}"))
					}
				}
			}
			"assert_invalid" | "assert_malformed" => {
				if c.get("module_type").text() == "text" {
					return None;
				}
				module(self).is_ok().then(|| format!("is fine, but want {}", c.get("text").text()))
			}
			"assert_unlinkable" | "assert_uninstantiable" => match module(self) {
				Err(e) => Some(format!("{e}")),
				Ok(m) => self.instance(&m).is_ok().then(|| "links".into()),
			},
			k => Some(format!("unknown command {k}")),
		}
	}
}

fn main() {
	let (mut good, mut bad) = (0, 0);
	let mut args = std::env::args().skip(1).peekable();
	let (mut jit, mut itself, mut mix, mut hard) = (None, false, None, false);
	while let Some(f) = args.next_if(|a| a.starts_with('-')) {
		match &*f {
			"-c" => {
				machine::start(&args.next().unwrap());
				// SAFETY: nothing runs compiled code yet
				unsafe { interp::ELSEWHERE = Some(|at, x| machine::get().unwrap().call(at, x)) };
			}
			"-j" => jit = args.next(),
			"-s" => itself = true,
			"-m" => mix = Some(args.next().unwrap().parse().unwrap()),
			"-h" => hard = true,
			_ => panic!("what's {f}?"),
		}
	}
	let mut jit = jit.map(|f| Jit::new(&std::fs::read(f).unwrap(), itself));
	if let (Some(j), Some(_)) = (&mut jit, mix) {
		j.apart();
	}
	let (mut modules, mut compiled, mut stops, mut went) = (0, 0, 0, 0);
	for f in args {
		let text = std::fs::read(&f).unwrap();
		let j = Parse(&text, 0).value();
		let mut t = Test { jit, mix, hard, ..Test::default() };
		t.setup();
		for c in j.get("commands").list() {
			match t.command(Path::new(&f).parent().unwrap(), c) {
				None => good += 1,
				Some(e) => {
					bad += 1;
					println!("{}:{}: {}: {e}", j.get("source_filename").text(), c.get("line").text(), c.get("type").text());
				}
			}
		}
		bad += t.seen.differ;
		(modules, compiled) = (modules + t.seen.modules, compiled + t.seen.compiled);
		let m = t.store.as_mut().unwrap().mix();
		(stops, went) = (stops + m.stops, went + m.went);
		jit = t.jit;
	}
	if jit.is_some() {
		println!("{compiled} of {modules} modules compiled");
	}
	if jit.is_some() || mix.is_some() || hard {
		println!("went {went} times between compiled & interpreted code, moved all at some of {stops} stops");
	}
	println!("{good} passed, {bad} failed");
	std::process::exit((bad > 0) as i32);
}
