// Processes: each command runs on a thread of its own, with its own fds.
// In waxos those are the kernel's threads; with one CPU they take turns.
// A pipe joins one command's stdout to the next one's stdin, all inside waxhost.
// The shell is a wasm program, wash: it starts commands with waxos.spawn, see wasi.rs
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::ffi::OsString;
use std::fs::File;
use std::io::{IsTerminal, Read, Write};
use std::mem::ManuallyDrop;
use std::os::fd::FromRawFd;
use std::path::PathBuf;
use std::sync::atomic::{AtomicI32, AtomicU64, AtomicUsize, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Condvar, Mutex, OnceLock};

// how much a pipe holds before its writer waits
pub const PIPE_SIZE: usize = 64 << 10;
// each command's stack. Wasm calls may use 4 MiB of it, see max_wasm_stack; the rest is for waxhost
const STACK: usize = 8 << 20;
// how many threads are kept for later commands once theirs ends. Each keeps its stack
const MAXIDLE: usize = 4;

// memory commands leave free in waxos, for waxhost itself: a failed allocation there ends everything.
// It's less than the kernel keeps from files, so rm still runs when /tmp is full
const RESERVE: usize = 64 << 20;

// Whether there's room for n more bytes. Only waxos can say: Linux counts its file cache as used
pub fn room(n: usize) -> bool {
	static WAXOS: OnceLock<bool> = OnceLock::new();
	let waxos = *WAXOS.get_or_init(|| {
		// SAFETY: uname only writes to u
		let u = unsafe {
			let mut u: libc::utsname = std::mem::zeroed();
			libc::uname(&mut u);
			u
		};
		u.sysname.iter().zip(b"waxos\0").all(|(a, b)| *a as u8 == *b)
	});
	if !waxos {
		return true;
	}
	// SAFETY: sysinfo only writes to s
	let s = unsafe {
		let mut s: libc::sysinfo = std::mem::zeroed();
		libc::sysinfo(&mut s);
		s
	};
	s.freeram as usize >= n.saturating_add(RESERVE)
}

// Counts changes to pipes & commands that ended, so poll & wait can sleep until there's one
static CHANGES: AtomicU64 = AtomicU64::new(0);
static WATCHERS: AtomicUsize = AtomicUsize::new(0);
static CHANGED: (Mutex<()>, Condvar) = (Mutex::new(()), Condvar::new());

pub fn changed() {
	CHANGES.fetch_add(1, Ordering::SeqCst);
	if WATCHERS.load(Ordering::SeqCst) > 0 {
		let _g = CHANGED.0.lock().unwrap();
		CHANGED.1.notify_all();
	}
}

// Make one, look at what's wanted, then wait: a change after it was made ends the wait
pub struct Watch(u64);

impl Watch {
	pub fn new() -> Watch {
		WATCHERS.fetch_add(1, Ordering::SeqCst);
		Watch(CHANGES.load(Ordering::SeqCst))
	}
	// None waits as long as it takes
	pub fn wait(&self, most: Option<std::time::Duration>) {
		let g = CHANGED.0.lock().unwrap();
		let same = |_: &mut ()| CHANGES.load(Ordering::SeqCst) == self.0;
		match most {
			None => drop(CHANGED.1.wait_while(g, same).unwrap()),
			Some(t) => drop(CHANGED.1.wait_timeout_while(g, t, same).unwrap()),
		}
	}
}

impl Drop for Watch {
	fn drop(&mut self) {
		WATCHERS.fetch_sub(1, Ordering::SeqCst);
	}
}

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
		let left = if self.write { &mut s.writers } else { &mut s.readers };
		*left -= 1;
		// copies come & go as commands start: only the last to go changes anything
		if *left == 0 {
			self.p.cv.notify_all();
			changed();
		}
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
		changed();
		Ok(n)
	}
	// When a read or write here wouldn't wait: how many bytes it can move, & whether the other end is gone
	pub fn ready(&self) -> Option<(usize, bool)> {
		let s = self.p.s.lock().unwrap();
		let (n, gone) = if self.write { (PIPE_SIZE.saturating_sub(s.buf.len()), s.readers == 0) } else { (s.buf.len(), s.writers == 0) };
		(n > 0 || gone).then_some((n, gone))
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
			changed();
		}
		Ok(())
	}
}

// Writes b with f, which gets what's left & how many went before. An error after some went gives that count
pub fn all(b: &[u8], mut f: impl FnMut(&[u8], usize) -> std::io::Result<usize>) -> std::io::Result<usize> {
	let mut done = 0;
	while done < b.len() {
		match f(&b[done..], done) {
			Ok(0) => break,
			Ok(k) => done += k,
			Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
			Err(e) if done == 0 => return Err(e),
			Err(_) => break,
		}
	}
	Ok(done)
}

// What a command has open at one of its fds. Copies share the file & its position
#[derive(Clone)]
pub enum Fd {
	// waxhost's own stdin, stdout or stderr: 0, 1 or 2
	Std(i32),
	// a preopened dir, given to the program by name
	Pre(&'static str),
	Dir(PathBuf),
	File(Arc<Mutex<File>>),
	PipeR(End),
	PipeW(End),
}

// waxhost's own fd n as a file, not through std's buffers
fn std_file(n: i32) -> ManuallyDrop<File> {
	// SAFETY: 0 to 2 are never closed, & ManuallyDrop keeps this from closing them
	ManuallyDrop::new(unsafe { File::from_raw_fd(n) })
}

pub fn std_meta(n: i32) -> std::io::Result<std::fs::Metadata> {
	std_file(n).metadata()
}

pub fn std_tty(n: i32) -> bool {
	std_file(n).is_terminal()
}

impl Fd {
	// None when it isn't for reading
	pub fn read(&self, b: &mut [u8]) -> Option<std::io::Result<usize>> {
		Some(match self {
			Fd::Std(0) => {
				flush();
				// what std's stdin reads ahead, poll can't see
				(&*std_file(0)).read(b)
			}
			Fd::PipeR(p) => p.read(b),
			Fd::File(f) => f.lock().unwrap().read(b),
			_ => return None,
		})
	}
	// None when it isn't for writing. Gives less than b's length when an error came after that many
	pub fn write(&self, b: &[u8]) -> Option<std::io::Result<usize>> {
		Some(match self {
			Fd::Std(1) => std::io::stdout().write_all(b).map(|_| b.len()),
			Fd::Std(2) => std::io::stderr().write_all(b).map(|_| b.len()),
			Fd::PipeW(p) => p.write(b).map(|_| b.len()),
			Fd::File(f) => {
				let mut f = f.lock().unwrap();
				all(b, |b, _| f.write(b))
			}
			_ => return None,
		})
	}
}

// Writes a message of waxhost's to the stderr of the command with these fds
pub fn say(fds: &[Option<Fd>], s: &str) {
	if let Some(Some(f)) = fds.get(2) {
		let _ = f.write(format!("{s}\n").as_bytes());
	}
}

// Shows what's been written to waxhost's stdout so far
pub fn flush() {
	let _ = std::io::stdout().flush();
}

// The commands one started
pub struct Kids {
	// each sends its pid, status & times on tx when it ends
	pub tx: Sender<(i32, i32, Times)>,
	rx: Receiver<(i32, i32, Times)>,
	// those not waited for yet
	pub live: BTreeSet<i32>,
	// of those, the ones that ended
	pub done: BTreeMap<i32, (i32, Times)>,
}

impl Kids {
	pub fn new() -> Kids {
		let (tx, rx) = channel();
		Kids { tx, rx, live: BTreeSet::new(), done: BTreeMap::new() }
	}
	// Notes those that ended since last time
	pub fn reap(&mut self) {
		while let Ok((p, st, t)) = self.rx.try_recv() {
			self.done.insert(p, (st, t));
		}
	}
}

// What a command starts with, besides its args
pub struct Ctx {
	pub env: Vec<OsString>,
	pub cwd: PathBuf,
	pub pid: i32,
	pub umask: u32,
	pub fds: Vec<Option<Fd>>,
	// none, unless it takes another's place with exec
	pub kids: Kids,
}

impl Ctx {
	// The first command has waxhost's own, & pid 1
	pub fn first() -> Ctx {
		Ctx {
			env: std::env::vars_os()
				.map(|(mut k, v)| {
					k.push("=");
					k.push(v);
					k
				})
				.collect(),
			cwd: std::env::current_dir().unwrap_or_else(|_| "/".into()),
			pid: 1,
			// waxhost's own is made 0, as each command has one & applies it itself
			// SAFETY: umask only swaps a number
			umask: unsafe { libc::umask(0) } as u32,
			fds: (0..3).map(|n| Some(Fd::Std(n))).collect(),
			kids: Kids::new(),
		}
	}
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
	// this thread's times when its command started, as commands before it used the thread too
	static BEFORE: std::cell::Cell<Times> = const { std::cell::Cell::new([0; 2]) };
}

pub fn add_kids(t: Times) {
	let k = KIDS.get();
	KIDS.set([k[0] + t[0], k[1] + t[1]]);
}

// This thread's times
fn thread_times() -> Times {
	// SAFETY: getrusage only writes to r
	let r = unsafe {
		let mut r: libc::rusage = std::mem::zeroed();
		libc::getrusage(libc::RUSAGE_THREAD, &mut r);
		r
	};
	let ns = |t: libc::timeval| t.tv_sec as u64 * 1_000_000_000 + t.tv_usec as u64 * 1000;
	[ns(r.ru_utime), ns(r.ru_stime)]
}

// This command's times so far, & its waited for commands'. A command is one thread
pub fn times() -> (Times, Times) {
	let (t, b) = (thread_times(), BEFORE.get());
	([t[0] - b[0], t[1] - b[1]], KIDS.get())
}

// A command to run, then what tells its parent it ended
type Job = Box<dyn FnOnce() -> Box<dyn FnOnce()> + Send>;

// Threads whose command ended, waiting for another. A new thread's stack has to be cleared, which is slow in waxos
static IDLE: Mutex<Vec<Sender<Job>>> = Mutex::new(Vec::new());

// Starts a command on a thread of its own. done gets its exit status
// & times, with those of the commands it waited for
pub fn spawn(words: Vec<OsString>, cx: Ctx, done: impl FnOnce(i32, Times) + Send + 'static) -> std::io::Result<()> {
	let mut job: Job = Box::new(move || {
		KIDS.set([0; 2]);
		BEFORE.set(thread_times());
		let code = crate::command(words, cx);
		let (t, k) = times();
		Box::new(move || done(code, [t[0] + k[0], t[1] + k[1]]))
	});
	let idle = IDLE.lock().unwrap().pop();
	if let Some(t) = idle {
		match t.send(job) {
			Ok(()) => return Ok(()),
			Err(e) => job = e.0,
		}
	}
	if !room(STACK) {
		return Err(std::io::ErrorKind::OutOfMemory.into());
	}
	std::thread::Builder::new().stack_size(STACK).spawn(move || {
		let (tx, rx) = channel();
		loop {
			let done = job();
			// listed before the parent hears, so its next command can have this thread
			let mut idle = IDLE.lock().unwrap();
			let keep = idle.len() < MAXIDLE;
			if keep {
				idle.push(tx.clone());
			}
			drop(idle);
			done();
			if !keep {
				break;
			}
			let Ok(next) = rx.recv() else { break };
			job = next;
		}
	})?;
	Ok(())
}
