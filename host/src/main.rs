// waxhost runs WASI programs on wasmtime. On Linux it's a normal program, &
// in waxos the kernel loads it into ring 0 & answers its Linux syscalls.
//
// waxhost                 runs the command in /etc/waxos/init, which the layer picks
// waxhost wawk args..     run one command & exit with its status
// Each command runs on a thread of its own: see proc.rs
//
// Commands are WASI programs in $WAXBIN (default /bin), wasm, or scripts starting
// with #!
use std::ffi::OsString;

fn main() {
	let args: Vec<OsString> = std::env::args_os().skip(1).collect();
	std::process::exit(waxhost::run(args));
}
