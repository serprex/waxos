// same JIT.wasm FILE.wasm ..: runs each file interpreted & compiled by the JIT, calling its exports f0, f1 & on, which take nothing.
// What they give & what's in its memory "m" has to be the same after each. For what jit/vectors.awk & jit/gc.awk make
// same -m N .. leaves some funcs to the interpreter & -h moves all that can move, as spec.rs does
// same -w FILE.wasm ..: writes a FILE.json for each instead, which has what the interpreter gives for h0, h1 & on. It's for jit.rs
use interp::{Engine, Instance, Module, Store};
use native::Jit;

mod native;

fn run(e: &Engine, m: &Module, hard: bool) -> Vec<(String, Vec<u8>)> {
	let mut s = Store::new(e, ());
	s.mix().hard = hard;
	let i = Instance::new(&mut s, m, &[]).unwrap();
	let mut out = Vec::new();
	while let Some(f) = i.get_func(&s, &format!("f{}", out.len())) {
		let r = match f.call(&mut s, &[]) {
			Ok(v) => format!("{v:x?}"),
			Err(e) => format!("{e}"),
		};
		let m = i.get_memory(&s, "m").unwrap().data_and_store_mut(&mut s).0;
		out.push((r, m[..4096].to_vec()));
	}
	out
}

fn write(e: &Engine, f: &str) {
	let mut s = Store::new(e, ());
	let i = Instance::new(&mut s, &Module::new(e, &std::fs::read(f).unwrap()).unwrap(), &[]).unwrap();
	assert!(i.get_func(&s, "h0").is_some());
	let name = std::path::Path::new(f).file_name().unwrap().to_str().unwrap();
	let mut out = format!("{{\"commands\":[{{\"type\":\"module\",\"line\":0,\"filename\":\"{name}\"}}");
	for n in 0.. {
		let Some(h) = i.get_func(&s, &format!("h{n}")) else { break };
		let v = h.call(&mut s, &[]).unwrap()[0];
		out += &format!(
			",\n{{\"type\":\"assert_return\",\"line\":{n},\"action\":{{\"type\":\"invoke\",\"field\":\"h{n}\",\"args\":[]}},\"expected\":[{{\"type\":\"i64\",\"value\":\"{v}\"}}]}}"
		);
	}
	std::fs::write(f.replace(".wasm", ".json"), out + "]}").unwrap();
}

fn main() {
	let mut args = std::env::args().skip(1);
	let mut jit = args.next().unwrap();
	let (mut mix, mut hard) = (None, false);
	while jit == "-m" || jit == "-h" {
		if jit == "-h" {
			hard = true;
		} else {
			mix = Some(args.next().unwrap().parse::<usize>().unwrap());
		}
		jit = args.next().unwrap();
	}
	if jit == "-w" {
		args.for_each(|f| write(&Engine::new(), &f));
		return;
	}
	let mut jit = Jit::new(&std::fs::read(jit).unwrap(), false);
	if mix.is_some() {
		jit.apart();
	}
	let e = Engine::new();
	let (mut calls, mut bad) = (0, 0);
	for f in args {
		let b = std::fs::read(&f).unwrap();
		let mut n = jit.compile(&b).unwrap_or_else(|e| panic!("{f}: {e:?}"));
		if let Some(m) = mix {
			n.starts.iter_mut().enumerate().filter(|(i, _)| (i ^ m).wrapping_mul(0x9e37_79b9) >> 7 & 1 != 0).for_each(|(_, s)| *s = 0);
		}
		// SAFETY: it's for this module, & its code stays till we end
		let m = unsafe { Module::compiled(&e, &b, n) }.unwrap();
		let want = run(&e, &Module::new(&e, &b).unwrap(), false);
		assert!(!want.is_empty());
		for (i, (w, g)) in want.iter().zip(run(&e, &m, hard)).enumerate() {
			calls += 1;
			if *w != g {
				bad += 1;
				println!("{f} f{i}\n  interpreted {}\n  compiled    {}{}", w.0, g.0, if w.1 == g.1 { "" } else { ", & memory differs" });
			}
		}
	}
	println!("{calls} calls, {bad} differ");
	std::process::exit((bad > 0) as i32);
}
