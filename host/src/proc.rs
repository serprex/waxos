// Processes: each command runs on a thread of its own, with its own stdin, stdout & stderr.
// In waxos those are the kernel's threads; with one CPU they take turns.
// A pipe joins one command's stdout to the next one's stdin, all inside waxhost.
// The shell is a wasm program, wash: it starts commands with waxos.spawn, see wasi.rs
use std::collections::VecDeque;
use std::fs::File;
use std::io::{IsTerminal, Read, Write};
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread::JoinHandle;

// how much a pipe holds before its writer waits
const PIPE_SIZE: usize = 64 << 10;
// each command's stack, which wasm calls run on
const STACK: usize = 32 << 20;

#[derive(Default)]
struct PipeState {
	buf: VecDeque<u8>,
	readers: usize,
	writers: usize,
}

#[derive(Default)]
struct Pipe {
	s: Mutex<PipeState>,
	cv: Condvar,
}

// One end of a pipe. Copies count as more readers or writers; when the last writer
// goes the reader gets end of file, & when the last reader goes writes fail
pub struct End {
	p: Arc<Pipe>,
	write: bool,
}

impl End {
	fn new(p: &Arc<Pipe>, write: bool) -> End {
		let mut s = p.s.lock().unwrap();
		if write { s.writers += 1 } else { s.readers += 1 }
		End { p: p.clone(), write }
	}
}

impl Clone for End {
	fn clone(&self) -> End {
		End::new(&self.p, self.write)
	}
}

impl Drop for End {
	fn drop(&mut self) {
		let mut s = self.p.s.lock().unwrap();
		if self.write { s.writers -= 1 } else { s.readers -= 1 }
		self.p.cv.notify_all();
	}
}

pub fn pipe() -> (End, End) {
	let p = Arc::new(Pipe::default());
	(End::new(&p, false), End::new(&p, true))
}

// A pipe already holding b, more than PIPE_SIZE too, with nothing more to come
pub fn filled(b: &[u8]) -> End {
	let (r, w) = pipe();
	w.p.s.lock().unwrap().buf.extend(b);
	r
}

impl End {
	pub fn read(&self, b: &mut [u8]) -> std::io::Result<usize> {
		let mut s = self.p.s.lock().unwrap();
		while s.buf.is_empty() && s.writers > 0 {
			s = self.p.cv.wait(s).unwrap();
		}
		let n = b.len().min(s.buf.len());
		for (d, c) in b.iter_mut().zip(s.buf.drain(..n)) {
			*d = c;
		}
		self.p.cv.notify_all();
		Ok(n)
	}
	pub fn write(&self, mut b: &[u8]) -> std::io::Result<()> {
		let mut s = self.p.s.lock().unwrap();
		while !b.is_empty() {
			if s.readers == 0 {
				return Err(std::io::ErrorKind::BrokenPipe.into());
			}
			let room = PIPE_SIZE.saturating_sub(s.buf.len());
			if room == 0 {
				s = self.p.cv.wait(s).unwrap();
				continue;
			}
			let n = room.min(b.len());
			s.buf.extend(&b[..n]);
			b = &b[n..];
			self.p.cv.notify_all();
		}
		Ok(())
	}
}

// Where a command reads from
#[derive(Clone)]
pub enum In {
	Std,
	Pipe(End),
	File(Arc<Mutex<File>>),
}

// Where a command writes to
#[derive(Clone)]
pub enum Out {
	Std,
	Err,
	Pipe(End),
	File(Arc<Mutex<File>>),
}

impl In {
	pub fn read(&self, b: &mut [u8]) -> std::io::Result<usize> {
		match self {
			In::Std => {
				let _ = std::io::stdout().flush();
				std::io::stdin().read(b)
			}
			In::Pipe(p) => p.read(b),
			In::File(f) => f.lock().unwrap().read(b),
		}
	}
}

impl Out {
	pub fn write(&self, b: &[u8]) -> std::io::Result<()> {
		match self {
			Out::Std => std::io::stdout().write_all(b),
			Out::Err => std::io::stderr().write_all(b),
			Out::Pipe(p) => p.write(b),
			Out::File(f) => f.lock().unwrap().write_all(b),
		}
	}
}

// A command's stdin, stdout & stderr
#[derive(Clone)]
pub struct Stdio(pub In, pub Out, pub Out);

// What else a command starts with: its environment, current dir, pid & umask
#[derive(Clone)]
pub struct Ctx {
	pub env: Vec<String>,
	pub cwd: std::path::PathBuf,
	pub pid: i32,
	pub umask: u32,
}

// The umask waxhost started with. Its own is made 0, as each command has one & applies it itself.
// SAFETY: umask only swaps a number
static UMASK: std::sync::LazyLock<u32> = std::sync::LazyLock::new(|| unsafe { libc::umask(0) } as u32);

thread_local! {
	static CTX: std::cell::RefCell<Option<Ctx>> = const { std::cell::RefCell::new(None) };
}

// This command's Ctx. The first command has waxhost's own, & pid 1
pub fn ctx() -> Ctx {
	CTX.with_borrow(|c| c.clone()).unwrap_or_else(|| Ctx {
		env: std::env::vars().map(|(k, v)| format!("{k}={v}")).collect(),
		cwd: std::env::current_dir().unwrap_or_else(|_| "/".into()),
		pid: 1,
		umask: *UMASK,
	})
}

thread_local! {
	static STDIO: std::cell::RefCell<Stdio> = const { std::cell::RefCell::new(Stdio(In::Std, Out::Std, Out::Err)) };
}

// This command's stdin, stdout & stderr
pub fn stdio() -> Stdio {
	STDIO.with_borrow(|s| s.clone())
}

pub fn write_err(b: &[u8]) -> std::io::Result<()> {
	stdio().2.write(b)
}

pub fn read(b: &mut [u8]) -> std::io::Result<usize> {
	stdio().0.read(b)
}

pub fn write(b: &[u8]) -> std::io::Result<()> {
	stdio().1.write(b)
}

pub fn flush() {
	if let Out::Std = stdio().1 {
		let _ = std::io::stdout().flush();
	}
}

// Whether stdout is a terminal, so line buffered
pub fn tty_out() -> bool {
	matches!(stdio().1, Out::Std) && std::io::stdout().is_terminal()
}

// Whether stdin & stderr are terminals
pub fn tty_in() -> bool {
	matches!(stdio().0, In::Std) && std::io::stdin().is_terminal()
}

pub fn tty_err() -> bool {
	matches!(stdio().2, Out::Err) && std::io::stderr().is_terminal()
}

static NEXT_PID: AtomicI32 = AtomicI32::new(2);

// A new process id, for waxos.spawn
pub fn next_pid() -> i32 {
	NEXT_PID.fetch_add(1, Ordering::Relaxed)
}

// User & system CPU time, in ns
pub type Times = [u64; 2];

thread_local! {
	// the times of the commands this one started & waited for, & of those they waited for
	static KIDS: std::cell::Cell<Times> = const { std::cell::Cell::new([0; 2]) };
}

pub fn add_kids(t: Times) {
	let k = KIDS.get();
	KIDS.set([k[0] + t[0], k[1] + t[1]]);
}

// This command's times so far, & its waited for commands'. A command is one thread
pub fn times() -> (Times, Times) {
	// SAFETY: getrusage only writes to r
	let r = unsafe {
		let mut r: libc::rusage = std::mem::zeroed();
		libc::getrusage(libc::RUSAGE_THREAD, &mut r);
		r
	};
	let ns = |t: libc::timeval| t.tv_sec as u64 * 1_000_000_000 + t.tv_usec as u64 * 1000;
	([ns(r.ru_utime), ns(r.ru_stime)], KIDS.get())
}

// Starts a command on a thread of its own with this stdio & ctx. done gets its exit status
// & times, with those of the commands it waited for
pub fn spawn(words: Vec<String>, io: Stdio, cx: Ctx, done: impl FnOnce(i32, Times) + Send + 'static) -> std::io::Result<JoinHandle<()>> {
	std::thread::Builder::new().stack_size(STACK).spawn(move || {
		STDIO.set(io);
		CTX.set(Some(cx));
		let code = crate::command(&words);
		flush();
		// drop our pipe ends now, so the next command sees end of file
		STDIO.set(Stdio(In::Std, Out::Std, Out::Err));
		let (t, k) = times();
		done(code, [t[0] + k[0], t[1] + k[1]])
	})
}
