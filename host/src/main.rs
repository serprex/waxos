// waxhost runs WASI programs on wasmtime. On Linux it's a normal program.
// In waxos the kernel loads it into ring 0 & answers its Linux syscalls,
// so the same binary runs in both places.
//
// waxhost                 runs the command in /etc/waxos/init, which the layer picks
// waxhost wawk args..     run one command & exit with its status
// Each command runs on a thread of its own: see proc.rs
//
// Commands are WASI programs in $WAXBIN (default /bin), wasm or wat, or scripts starting
// with #!. wawk & luwa are too: shims that load the runtimes from /lib
use std::path::PathBuf;

mod proc;
mod wasi;

use std::sync::OnceLock;
use wasmtime::{Config, Engine, Result};

pub fn bin() -> PathBuf {
	std::env::var_os("WAXBIN").map_or_else(|| PathBuf::from("/bin"), PathBuf::from)
}

// An error that stops wasm to end the program with this status, for proc_exit
#[derive(Debug)]
pub struct Exit(pub i32);
impl std::fmt::Display for Exit {
	fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
		write!(f, "exit {}", self.0)
	}
}
impl std::error::Error for Exit {}
fn new_engine() -> Result<Engine> {
	let mut c = Config::new();
	c.wasm_gc(true)
		.wasm_function_references(true)
		.wasm_exceptions(true)
		.wasm_tail_call(true)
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

// One engine for all threads, so compiled modules are shared
static ENGINE: OnceLock<Engine> = OnceLock::new();

fn main() {
	let args: Vec<String> = std::env::args().skip(1).collect();
	let engine = match new_engine() {
		Ok(e) => e,
		Err(e) => {
			eprintln!("waxhost: {e:?}");
			std::process::exit(1);
		}
	};
	let _ = ENGINE.set(engine);
	let code = if args.is_empty() {
		match std::fs::read_to_string("/etc/waxos/init") {
			Ok(s) if s.split_whitespace().next().is_some() => {
				command(s.split_whitespace().map(String::from).collect(), proc::Ctx::first())
			}
			_ => {
				eprintln!("waxhost: no command in /etc/waxos/init");
				1
			}
		}
	} else {
		command(args, proc::Ctx::first())
	};
	std::process::exit(code);
}

// Runs one command on this thread, & those that take its place with exec. Its fds are closed once it ends
pub fn command(mut args: Vec<String>, mut cx: proc::Ctx) -> i32 {
	loop {
		let Some(file) = wasi::find(&args[0], &cx.cwd) else {
			proc::say(&cx.fds, &format!("{}: not found", args[0]));
			return 127;
		};
		match wasi::run(ENGINE.get().unwrap(), &file, &args, cx) {
			Ok(wasi::End::Exit(code)) => return code,
			Ok(wasi::End::Exec(a, c)) => (args, cx) = (a, c),
			Err(e) => {
				eprintln!("{}: {e:?}", args[0]);
				return 1;
			}
		}
	}
}
