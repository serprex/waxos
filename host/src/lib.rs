// waxhost as a library: the flat image for waxos links it with musl & crt.S,
// & main.rs gives it the Linux entry point.
use std::ffi::OsString;
use std::path::PathBuf;
use std::sync::OnceLock;

mod jit;
pub mod locks;
pub mod proc;

// wasi.rs is built once for each engine, till ours has shown it does all wasmtime does. Then wasmtime goes
#[path = "."]
#[allow(clippy::duplicate_mod)]
pub mod ours {
	#[path = "engine/ours.rs"]
	mod engine;
	#[path = "wasi.rs"]
	pub mod wasi;
}
#[path = "."]
#[allow(clippy::duplicate_mod)]
pub mod theirs {
	#[path = "engine/wasmtime.rs"]
	mod engine;
	#[path = "wasi.rs"]
	pub mod wasi;
}

use ours::wasi::find;

// Whether WAXENGINE asks for wasmtime
fn wasmtime() -> bool {
	static IS: OnceLock<bool> = OnceLock::new();
	*IS.get_or_init(|| std::env::var_os("WAXENGINE").is_some_and(|e| e == "wasmtime"))
}

// How a program ended: for good, or by exec, with what to run in its place
pub enum End {
	Exit(proc::Ended),
	Exec(Vec<OsString>, proc::Ctx),
}

pub fn bin() -> PathBuf {
	std::env::var_os("WAXBIN").map_or_else(|| PathBuf::from("/bin"), PathBuf::from)
}

// An error that stops wasm to end the program: with this status, for proc_exit, or by a signal
#[derive(Debug)]
pub struct Exit(pub proc::Ended);
impl std::fmt::Display for Exit {
	fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
		write!(f, "exit {}", self.0.0)
	}
}
impl std::error::Error for Exit {}

// Has each command that's in wasm call proc::ticked
pub fn tick() {
	ours::wasi::tick();
	theirs::wasi::tick();
}

// Runs waxhost's command line: none takes it from /etc/waxos/init, else one command
pub fn run(args: Vec<OsString>) -> i32 {
	proc::keys();
	if args.is_empty() {
		match std::fs::read_to_string("/etc/waxos/init") {
			Ok(s) if s.split_whitespace().next().is_some() => {
				command(s.split_whitespace().map(OsString::from).collect(), proc::Ctx::first()).0
			}
			_ => {
				eprintln!("waxhost: no command in /etc/waxos/init");
				1
			}
		}
	} else {
		command(args, proc::Ctx::first()).0
	}
}

// Runs one command on this thread, & those that take its place with exec. Its fds are closed once it ends
pub fn command(mut args: Vec<OsString>, mut cx: proc::Ctx) -> proc::Ended {
	loop {
		let Some(file) = find(&args[0], &cx.cwd) else {
			proc::say(&cx.fds, &format!("{}: not found", args[0].display()));
			return proc::Ended(127, 0);
		};
		let r = if wasmtime() {
			theirs::wasi::run(&file, &args, cx).map_err(|e| format!("{e:?}"))
		} else {
			ours::wasi::run(&file, &args, cx).map_err(|e| format!("{e:?}"))
		};
		match r {
			Ok(End::Exit(how)) => return how,
			Ok(End::Exec(a, c)) => (args, cx) = (a, c),
			Err(e) => {
				eprintln!("{}: {e}", args[0].display());
				return proc::Ended(1, 0);
			}
		}
	}
}

// Entry for the flat image: musl's __libc_start_main calls it as main(argc,
// argv, envp) (host/crt.S). std's startup is skipped, so the env is set here
// as ld's crt would.
#[unsafe(no_mangle)]
pub extern "C" fn wax_main(argc: i32, argv: *const *const u8, envp: *const *const u8) -> i32 {
	let take = |p: *const *const u8, n: Option<usize>| -> Vec<OsString> {
		let mut v = Vec::new();
		if !p.is_null() {
			let mut i = 0;
			unsafe {
				loop {
					if let Some(n) = n && i >= n {
						break;
					}
					let Some(&q) = p.add(i).as_ref().filter(|q| !q.is_null()) else { break };
					let l = libc::strlen(q as *const libc::c_char);
					v.push(std::os::unix::ffi::OsStringExt::from_vec(core::slice::from_raw_parts(q, l).to_vec()));
					i += 1;
				}
			}
		}
		v
	};
	let mut args = take(argv, Some(argc as usize));
	if !args.is_empty() {
		args.remove(0);
	}
	for e in take(envp, None) {
		if let Some((k, v)) = e.to_str().and_then(|s| s.split_once('=')) {
			unsafe { std::env::set_var(k, v) };
		}
	}
	run(args)
}
