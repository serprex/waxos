// Processes: each command runs on a thread of its own, with its own fds.
// In waxos those are the kernel's threads, which it spreads over the cores.
// A pipe joins one command's stdout to the next one's stdin, all inside waxhost.
// The shell is a wasm program, wash: it starts commands with waxos.spawn, see wasi.rs
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::ffi::OsString;
use std::fs::File;
use std::io::{IsTerminal, Read, Write};
use std::mem::ManuallyDrop;
use std::os::fd::{AsRawFd, FromRawFd};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock};

// how much a pipe holds before its writer waits
pub const PIPE_SIZE: usize = 64 << 10;
// a write this small to a pipe isn't split
const PIPE_BUF: usize = 4096;
// each command's stack. Wasm calls may use 4 MiB of it, see max_wasm_stack; the rest is for waxhost
const STACK: usize = 8 << 20;
// how many threads are kept for later commands once theirs ends. Each keeps its stack
const MAXIDLE: usize = 4;

// memory commands leave free in waxos, for waxhost itself: a failed allocation there ends everything.
// It's less than the kernel keeps from files, so rm still runs when /tmp is full
const RESERVE: usize = 64 << 20;

// Whether there's room for n more bytes. Only waxos can say: Linux counts its file cache as used
pub fn room(n: usize) -> bool {
	if !waxos() {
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

// Whether this runs in waxos, not on Linux
fn waxos() -> bool {
	static WAXOS: OnceLock<bool> = OnceLock::new();
	*WAXOS.get_or_init(|| {
		// SAFETY: uname only writes to u
		let u = unsafe {
			let mut u: libc::utsname = std::mem::zeroed();
			libc::uname(&mut u);
			u
		};
		u.sysname.iter().zip(b"waxos\0").all(|(a, b)| *a as u8 == *b)
	})
}

// The time in ns: clock 0 is since 1970, the others since the first call
pub fn clock(id: i32) -> u64 {
	if id == 0 {
		std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_nanos() as u64)
	} else {
		static START: OnceLock<std::time::Instant> = OnceLock::new();
		START.get_or_init(std::time::Instant::now).elapsed().as_nanos() as u64
	}
}

// Counts changes to pipes & commands that ended, so poll & wait can sleep until there's one
static CHANGES: AtomicU64 = AtomicU64::new(0);
static WATCHERS: AtomicUsize = AtomicUsize::new(0);
static CHANGED: (Mutex<()>, Condvar) = (Mutex::new(()), Condvar::new());

pub fn changed() {
	// SeqCst here & in Watch: we count a change then look for watchers, they count themselves then look for changes.
	// One of us must see the other, or they sleep through it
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
		Watch(CHANGES.load(Ordering::Acquire))
	}
	// None waits as long as it takes
	pub fn wait(&self, most: Option<std::time::Duration>) {
		let _s = Asleep::new();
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
		WATCHERS.fetch_sub(1, Ordering::Relaxed);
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
	// whether calls on its read & write ends don't wait
	nb: [AtomicBool; 2],
}

// what a call that would wait gives, when it's not to
fn again() -> std::io::Error {
	std::io::Error::from_raw_os_error(libc::EAGAIN)
}

impl Pipe {
	// Waits for a change, or gives an error when this command gets a signal
	fn wait<'a>(self: &'a Arc<Pipe>, s: MutexGuard<'a, PipeState>) -> std::io::Result<MutexGuard<'a, PipeState>> {
		let Some(me) = me() else { return Ok(self.cv.wait(s).unwrap()) };
		me.on.lock().unwrap().pipe = Some(self.clone());
		// looked at after pipe is set: a signal that comes later than this sees it, & wakes us
		let r = if me.interrupted() {
			Err(std::io::ErrorKind::Interrupted.into())
		} else {
			let _s = Asleep::new();
			Ok(self.cv.wait(s).unwrap())
		};
		me.on.lock().unwrap().pipe = None;
		r
	}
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
			if self.p.nb[0].load(Ordering::Relaxed) {
				return Err(again());
			}
			s = self.p.wait(s)?;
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
	// Gives less than b's length when a signal came after that many, or when that's all it can do without waiting
	pub fn write(&self, mut b: &[u8]) -> std::io::Result<usize> {
		let all = b.len();
		let mut s = self.p.s.lock().unwrap();
		while !b.is_empty() {
			if s.readers == 0 {
				return Err(std::io::ErrorKind::BrokenPipe.into());
			}
			let room = PIPE_SIZE.saturating_sub(s.buf.len());
			if self.p.nb[1].load(Ordering::Relaxed) {
				if b.len() == all && room < all.min(PIPE_BUF) {
					return Err(again());
				}
				if room == 0 {
					break;
				}
			}
			if room == 0 {
				s = match self.p.wait(s) {
					Ok(s) => s,
					Err(e) if b.len() == all => return Err(e),
					Err(_) => break,
				};
				continue;
			}
			let n = room.min(b.len());
			s.buf.extend(&b[..n]);
			b = &b[n..];
			self.p.cv.notify_all();
			changed();
		}
		Ok(all - b.len())
	}
}

// Writes b at byte at, also when f has O_APPEND: Linux's own pwrite then goes to the end
pub fn write_at(f: &File, b: &[u8], at: u64) -> std::io::Result<usize> {
	use std::os::unix::fs::FileExt;
	// since Linux 6.9
	const RWF_NOAPPEND: i32 = 0x20;
	let v = libc::iovec { iov_base: b.as_ptr() as *mut libc::c_void, iov_len: b.len() };
	// SAFETY: v is one iovec, for bytes that are only read
	let n = unsafe {
		if libc::fcntl(f.as_raw_fd(), libc::F_GETFL) & libc::O_APPEND == 0 {
			return f.write_at(b, at);
		}
		libc::syscall(libc::SYS_pwritev2, f.as_raw_fd(), &v, 1usize, at, 0usize, RWF_NOAPPEND)
	};
	if n >= 0 {
		return Ok(n as usize);
	}
	let e = std::io::Error::last_os_error();
	// waxos doesn't have that call, but its pwrite does it right
	if matches!(e.raw_os_error(), Some(libc::ENOSYS | libc::EOPNOTSUPP)) { f.write_at(b, at) } else { Err(e) }
}

// Writes b with f, which gets what's left & how many went before. An error after some went gives that count
pub fn all(b: &[u8], mut f: impl FnMut(&[u8], usize) -> std::io::Result<usize>) -> std::io::Result<usize> {
	let mut done = 0;
	while done < b.len() {
		match f(&b[done..], done) {
			Ok(0) => break,
			Ok(k) => done += k,
			Err(e) if e.kind() == std::io::ErrorKind::Interrupted && !me().is_some_and(|m| m.interrupted()) => {}
			Err(e) if done == 0 => return Err(e),
			Err(_) => break,
		}
	}
	Ok(done)
}

// An open file. raw is its fd, to ask what it is while another thread holds the lock & waits in a read
pub struct Open {
	raw: i32,
	file: Mutex<File>,
	// O_NONBLOCK
	nb: AtomicBool,
	// whether it's a terminal, once a read asked
	tty: OnceLock<bool>,
}

impl Open {
	// nb is whether it was opened with O_NONBLOCK
	pub fn new(f: File, nb: bool) -> Arc<Open> {
		Arc::new(Open { raw: f.as_raw_fd(), file: Mutex::new(f), nb: AtomicBool::new(nb), tty: OnceLock::new() })
	}
	fn tty(&self) -> bool {
		// SAFETY: self has the file, so it's open
		*self.tty.get_or_init(|| unsafe { libc::isatty(self.raw) } == 1)
	}
	pub fn meta(&self) -> std::io::Result<std::fs::Metadata> {
		// SAFETY: self has the file, so it's open, & ManuallyDrop keeps this from closing it
		ManuallyDrop::new(unsafe { File::from_raw_fd(self.raw) }).metadata()
	}
	// The system has the flag too for a fifo. Not for a terminal, as whoever ran waxhost may have it open
	fn nonblock(&self, on: bool) {
		use std::os::unix::fs::FileTypeExt;
		self.nb.store(on, Ordering::Relaxed);
		if !self.meta().is_ok_and(|m| m.file_type().is_fifo()) {
			return;
		}
		// SAFETY: these only change the open file's flags
		unsafe {
			let was = libc::fcntl(self.raw, libc::F_GETFL);
			let to = if on { was | libc::O_NONBLOCK } else { was & !libc::O_NONBLOCK };
			libc::fcntl(self.raw, libc::F_SETFL, to);
		}
	}
}

// its locks go with the last fd that has it
impl Drop for Open {
	fn drop(&mut self) {
		crate::locks::free(crate::locks::Owner::Open(self as *const Open as usize), None);
	}
}

impl std::ops::Deref for Open {
	type Target = Mutex<File>;
	fn deref(&self) -> &Mutex<File> {
		&self.file
	}
}

// An open dir. It's known by its fd, so it can be renamed
pub struct Dir {
	pub file: File,
}

impl Dir {
	fn with(p: &std::path::Path, flags: i32) -> std::io::Result<Arc<Dir>> {
		use std::os::unix::fs::OpenOptionsExt;
		let file = std::fs::OpenOptions::new().read(true).custom_flags(libc::O_DIRECTORY | flags).open(p)?;
		Ok(Arc::new(Dir { file }))
	}
	pub fn open(p: &std::path::Path) -> std::io::Result<Arc<Dir>> {
		Dir::with(p, 0)
	}
	// One to be a current dir, which we may not be allowed to read
	pub fn place(p: &std::path::Path) -> std::io::Result<Arc<Dir>> {
		Dir::with(p, libc::O_PATH)
	}
	// Where it is now. When it was removed there's nothing at the path this gives
	pub fn path(&self) -> PathBuf {
		let p = PathBuf::from(format!("/proc/self/fd/{}", self.file.as_raw_fd()));
		std::fs::read_link(&p).unwrap_or(p)
	}
	// The same, but ENOENT when it was removed
	pub fn name(&self) -> std::io::Result<PathBuf> {
		use std::os::unix::fs::MetadataExt;
		let (p, m) = (self.path(), self.file.metadata()?);
		let at = std::fs::metadata(&p)?;
		if (at.dev(), at.ino()) == (m.dev(), m.ino()) { Ok(p) } else { Err(std::io::ErrorKind::NotFound.into()) }
	}
}

// What other commands can see of an fd. It doesn't keep the file open
pub enum Seen {
	Std(i32),
	Dir(std::sync::Weak<Dir>),
	File(std::sync::Weak<Open>),
}

impl Seen {
	pub fn of(f: &Fd) -> Option<Seen> {
		match f {
			Fd::Std(n) => Some(Seen::Std(*n)),
			Fd::Dir(d) => Some(Seen::Dir(Arc::downgrade(d))),
			Fd::File(f) => Some(Seen::File(Arc::downgrade(f))),
			// every command has the preopened dirs, & a pipe has no name
			Fd::Pre(_) | Fd::PipeR(_) | Fd::PipeW(_) => None,
		}
	}
	pub fn meta(&self) -> Option<std::fs::Metadata> {
		match self {
			Seen::Std(n) => std_meta(*n).ok(),
			Seen::Dir(d) => d.upgrade()?.file.metadata().ok(),
			Seen::File(f) => f.upgrade()?.meta().ok(),
		}
	}
}

// What a command has open at one of its fds. Copies share the file & its position
#[derive(Clone)]
pub enum Fd {
	// waxhost's own stdin, stdout or stderr: 0, 1 or 2
	Std(i32),
	// a preopened dir, given to the program by name
	Pre(&'static str),
	Dir(Arc<Dir>),
	File(Arc<Open>),
	PipeR(End),
	PipeW(End),
}

// waxhost's own fd n as a file, not through std's buffers
pub fn std_file(n: i32) -> ManuallyDrop<File> {
	// SAFETY: 0 to 2 are never closed, & ManuallyDrop keeps this from closing them
	ManuallyDrop::new(unsafe { File::from_raw_fd(n) })
}

pub fn std_meta(n: i32) -> std::io::Result<std::fs::Metadata> {
	std_file(n).metadata()
}

pub fn std_tty(n: i32) -> bool {
	std_file(n).is_terminal()
}

// O_NONBLOCK of waxhost's own three
static STDNB: [AtomicBool; 3] = [const { AtomicBool::new(false) }; 3];

// Whether fd raw can be read, or with POLLOUT written, now
fn can(raw: i32, how: i16) -> bool {
	let mut p = libc::pollfd { fd: raw, events: how, revents: 0 };
	// SAFETY: p is one pollfd
	unsafe { libc::poll(&mut p, 1, 0) != 0 }
}

// What to do before a read of fd raw that may wait for keys
fn keyboard(raw: i32, tty: bool, nb: bool) -> std::io::Result<()> {
	flush();
	if tty {
		behind(TTIN)?;
	}
	if nb && !can(raw, libc::POLLIN) { Err(again()) } else { Ok(()) }
}

impl Fd {
	// O_NONBLOCK, but for dirs, as they have no use for it
	fn flag(&self) -> Option<&AtomicBool> {
		match self {
			Fd::Std(n) => STDNB.get(*n as usize),
			Fd::File(f) => Some(&f.nb),
			Fd::PipeR(p) | Fd::PipeW(p) => Some(&p.p.nb[p.write as usize]),
			Fd::Pre(_) | Fd::Dir(_) => None,
		}
	}
	pub fn is_nonblock(&self) -> bool {
		self.flag().is_some_and(|f| f.load(Ordering::Relaxed))
	}
	// Has reads & writes here give EAGAIN when they'd wait. All who have the same open file see that
	pub fn nonblock(&self, on: bool) {
		if let Fd::File(f) = self {
			f.nonblock(on);
		} else if let Some(f) = self.flag() {
			f.store(on, Ordering::Relaxed);
		}
	}
	// The system's fd for a file, which has O_APPEND itself
	fn raw(&self) -> Option<i32> {
		match self {
			Fd::Std(n) => Some(*n),
			Fd::File(f) => Some(f.raw),
			_ => None,
		}
	}
	pub fn is_append(&self) -> bool {
		// SAFETY: it only asks for flags
		self.raw().is_some_and(|r| unsafe { libc::fcntl(r, libc::F_GETFL) } & libc::O_APPEND != 0)
	}
	// Has writes go to the end of a file or not, for all who have the same open file. Other fds have no use for it
	pub fn append(&self, on: bool) {
		if on == self.is_append() {
			return;
		}
		let Some(raw) = self.raw().filter(|r| std_meta(*r).is_ok_and(|m| m.is_file())) else { return };
		// SAFETY: these only change the open file's flags
		unsafe {
			let was = libc::fcntl(raw, libc::F_GETFL);
			libc::fcntl(raw, libc::F_SETFL, if on { was | libc::O_APPEND } else { was & !libc::O_APPEND });
		}
	}
	// None when it isn't for reading
	pub fn read(&self, b: &mut [u8]) -> Option<std::io::Result<usize>> {
		Some(match self {
			// more reads keys from stderr when the text is on stdin
			Fd::Std(n) if *n == 0 || std_tty(*n) => {
				if let Err(e) = keyboard(*n, std_tty(*n), self.is_nonblock()) {
					return Some(Err(e));
				}
				let _s = Asleep::new();
				// what std's stdin reads ahead, poll can't see
				(&*std_file(*n)).read(b)
			}
			Fd::PipeR(p) => p.read(b),
			Fd::File(f) => {
				if f.tty() && let Err(e) = keyboard(f.raw, true, self.is_nonblock()) {
					return Some(Err(e));
				}
				f.lock().unwrap().read(b)
			}
			_ => return None,
		})
	}
	// None when it isn't for writing. Gives less than b's length when an error came after that many
	pub fn write(&self, mut b: &[u8]) -> Option<std::io::Result<usize>> {
		if self.is_nonblock() {
			let raw = match self {
				Fd::Std(n) if *n > 0 => Some(*n),
				Fd::File(f) if f.tty() => Some(f.raw),
				_ => None,
			};
			if raw.is_some_and(|r| !can(r, libc::POLLOUT)) {
				return Some(Err(again()));
			}
			use std::os::unix::fs::FileTypeExt;
			// a pipe of the system under us has room for this much
			if raw.is_some_and(|r| std_meta(r).is_ok_and(|m| m.file_type().is_fifo())) {
				b = &b[..b.len().min(PIPE_BUF)];
			}
		}
		if away() {
			let raw = match self {
				Fd::Std(n) if std_tty(*n) => Some(*n),
				Fd::File(f) if f.tty() => Some(f.raw),
				_ => None,
			};
			if raw.is_some_and(tostop) && let Err(e) = behind(TTOU) {
				return Some(Err(e));
			}
		}
		Some(match self {
			Fd::Std(1) => std::io::stdout().write_all(b).map(|_| b.len()),
			Fd::Std(2) => std::io::stderr().write_all(b).map(|_| b.len()),
			Fd::PipeW(p) => p.write(b),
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

// Whether this command isn't in the group in front, in the session that has the terminal
fn away() -> bool {
	let front = FRONT.load(Ordering::Relaxed);
	front != 0 && me().is_some_and(|p| p.group.load(Ordering::Relaxed) != front && p.session.load(Ordering::Relaxed) == 1)
}

// Whether the terminal at raw has TOSTOP: only the group in front may write
fn tostop(raw: i32) -> bool {
	// SAFETY: t is all numbers, & only written
	unsafe {
		let mut t: libc::termios = std::mem::zeroed();
		libc::tcgetattr(raw, &mut t) == 0 && t.c_lflag & libc::TOSTOP != 0
	}
}

// Whether this command may use the terminal now. If it isn't in the group in front, its own group gets signal n: TTIN
// to read it, or TTOU to change it, & with TOSTOP to write
pub fn behind(n: i32) -> std::io::Result<()> {
	let Some(p) = me().filter(|_| away()) else { return Ok(()) };
	let g = p.group.load(Ordering::Relaxed);
	let eio = Err(std::io::Error::from_raw_os_error(libc::EIO));
	if (p.ignored.load(Ordering::Relaxed) | p.held.load(Ordering::Relaxed)) & 1 << n != 0 {
		return if n == TTOU { Ok(()) } else { eio };
	}
	let all: Vec<_> = {
		let t = PROCS.lock().unwrap();
		if orphaned(&t, g) {
			return eio;
		}
		t.values().filter(|o| o.group.load(Ordering::Relaxed) == g).cloned().collect()
	};
	for o in all {
		o.signal(n, Why::default());
	}
	Err(std::io::ErrorKind::Interrupted.into())
}

// Whether p has a parent that can look after its group: one in its session but another group
fn linked(t: &BTreeMap<i32, Arc<Proc>>, p: &Proc) -> bool {
	!p.orphan.load(Ordering::Relaxed)
		&& t.get(&p.ppid.load(Ordering::Relaxed)).is_some_and(|q| {
			q.session.load(Ordering::Relaxed) == p.session.load(Ordering::Relaxed) && q.group.load(Ordering::Relaxed) != p.group.load(Ordering::Relaxed)
		})
}

// Whether none in group g has such a parent, so if one stopped nobody would have it go on
fn orphaned(t: &BTreeMap<i32, Arc<Proc>>, g: i32) -> bool {
	!t.values().any(|p| p.group.load(Ordering::Relaxed) == g && linked(t, p))
}

// How a command ended: its status, & the signal that ended it or 0. The status is 128 & more then
#[derive(Clone, Copy, Debug)]
pub struct Ended(pub i32, pub i32);

// The commands one started
pub struct Kids {
	// each sends its pid, how it ended & times on tx when it ends
	pub tx: Sender<(i32, Ended, Times)>,
	rx: Receiver<(i32, Ended, Times)>,
	// those not waited for yet
	pub live: BTreeMap<i32, Arc<Proc>>,
	// of those, the ones that ended
	pub done: BTreeMap<i32, (Ended, Times)>,
}

impl Kids {
	pub fn new() -> Kids {
		let (tx, rx) = channel();
		Kids { tx, rx, live: BTreeMap::new(), done: BTreeMap::new() }
	}
	// Notes those that ended since last time
	pub fn reap(&mut self) {
		while let Ok((p, st, t)) = self.rx.try_recv() {
			self.done.insert(p, (st, t));
		}
	}
	// Those not waited for yet that pid means: that one, any with -1, those in group ours with 0, or in group -pid
	pub fn find(&self, pid: i32, ours: i32) -> impl Iterator<Item = &Arc<Proc>> {
		self.live.values().filter(move |p| match pid {
			-1 => true,
			1.. => p.pid == pid,
			_ => p.group.load(Ordering::Relaxed) == if pid == 0 { ours } else { pid.wrapping_neg() },
		})
	}
	// One of those that stopped, or with cont went on again, & by which signal. Each time is told once, but not when
	// it's to be kept
	pub fn moved(&self, pid: i32, ours: i32, cont: bool, keep: bool) -> Option<(i32, i32)> {
		self.find(pid, ours).filter(|p| !self.done.contains_key(&p.pid)).find_map(|p| {
			let n = p.stopsig.load(Ordering::Relaxed);
			let to = if keep { n } else { 0 };
			(n != 0 && (n == CONT) == cont && p.stopsig.compare_exchange(n, to, Ordering::Relaxed, Ordering::Relaxed).is_ok()).then_some((p.pid, n))
		})
	}
}

// What a command starts with, besides its args
pub struct Ctx {
	pub env: Vec<OsString>,
	pub cwd: Arc<Dir>,
	pub entry: Entry,
	pub umask: u32,
	pub fds: Vec<Option<Fd>>,
	// none, unless it takes another's place with exec
	pub kids: Kids,
}

impl Ctx {
	// The first command has waxhost's own, & pid 1
	pub fn first() -> Ctx {
		let c = Ctx {
			env: std::env::vars_os()
				.map(|(mut k, v)| {
					k.push("=");
					k.push(v);
					k
				})
				.collect(),
			cwd: Dir::place(".".as_ref()).or_else(|_| Dir::place("/".as_ref())).expect("no root dir"),
			entry: Entry::new(None, 0),
			// waxhost's own is made 0, as each command has one & applies it itself
			// SAFETY: umask only swaps a number
			umask: unsafe { libc::umask(0) } as u32,
			fds: (0..3).map(|n| Some(Fd::Std(n))).collect(),
			kids: Kids::new(),
		};
		c.entry.here();
		c
	}
}

// Signals, with Linux's numbers. In the masks below, signal n is bit n
pub const NSIG: i32 = 32;
const HUP: i32 = 1;
const INT: i32 = 2;
const QUIT: i32 = 3;
const KILL: i32 = 9;
const TERM: i32 = 15;
const CHLD: i32 = 17;
const CONT: i32 = 18;
const STOP: i32 = 19;
const TSTP: i32 = 20;
const TTIN: i32 = 21;
pub const TTOU: i32 = 22;
const WINCH: i32 = 28;
// what each does when it's not caught or ignored: STOP, TSTP, TTIN & TTOU stop the command, CHLD, CONT, URG & WINCH
// do nothing more, & the rest end it
const STOPS: u32 = 1 << STOP | 1 << TSTP | 1 << TTIN | 1 << TTOU;
const NOTHING: u32 = 1 << CHLD | 1 << CONT | 1 << 23 | 1 << WINCH;

// Why a signal came, as siginfo_t has it: who sent it, the code for how, an ended command's status or a timer's number,
// & how often a timer went by with its signal still waiting
#[derive(Clone, Copy, Default)]
pub struct Why {
	pub pid: i32,
	pub code: i32,
	pub status: i32,
	pub over: i32,
}
// codes, with Linux's numbers. 0 is one sent by kill
const EXITED: i32 = 1;
const KILLED: i32 = 2;
const STOPPED: i32 = 5;
const CONTINUED: i32 = 6;
const TIMER: i32 = -2;

// What a command's thread waits on, for signals to wake it
#[derive(Default)]
struct On {
	// a pthread_t
	thread: Option<usize>,
	pipe: Option<Arc<Pipe>>,
}

// A command that's running, for others to look at & signal
pub struct Proc {
	pub pid: i32,
	// 1 once the parent has ended
	pub ppid: AtomicI32,
	// whether that's so
	orphan: AtomicBool,
	// its process group: the pid of the first in it. Those it starts are in it too, unless kids says otherwise
	pub group: AtomicI32,
	// its session, the same way. The first command's has the terminal
	pub session: AtomicI32,
	// the group of those it starts: 0 is its own, NEW a new one for each, NEW_FRONT also puts that in front, &
	// NEW_SESSION gives it a session too
	pub kids: AtomicI32,
	// when it started, in ns since 1970
	pub start: u64,
	pub args: Mutex<Vec<OsString>>,
	// signals that came & weren't dealt with, & what's done with those that come
	pending: AtomicU32,
	ignored: AtomicU32,
	caught: AtomicU32,
	// those that wait while they aren't caught, & what the ones it starts have here
	held: AtomicU32,
	kidheld: AtomicU32,
	// why each last came
	pub why: Mutex<[Why; NSIG as usize]>,
	// whether CHLD is only for commands that end
	nostop: AtomicBool,
	// held while stopped, stopsig & the STOPS in pending change together
	stop: Mutex<()>,
	stopped: AtomicBool,
	// the signal that stopped it, or CONT once it went on, till its parent is told
	stopsig: AtomicI32,
	asleep: AtomicBool,
	// how often it has looked for signals
	looks: AtomicU64,
	// CPU time in ns, as of its last look or wait
	cpu: AtomicU64,
	// bytes its memories hold
	pub size: AtomicUsize,
	// its current dir & what it has at each fd, for the files call
	pub cwd: Mutex<std::sync::Weak<Dir>>,
	pub seen: Mutex<BTreeMap<usize, Seen>>,
	on: Mutex<On>,
}

pub const NEW: i32 = -1;
pub const NEW_FRONT: i32 = -2;
pub const NEW_SESSION: i32 = -3;

// the group keys on the terminal signal, or 0 for all commands
static FRONT: AtomicI32 = AtomicI32::new(0);

pub fn set_front(g: i32) {
	FRONT.store(g, Ordering::Relaxed);
}

pub fn front() -> i32 {
	FRONT.load(Ordering::Relaxed)
}

static PROCS: Mutex<BTreeMap<i32, Arc<Proc>>> = Mutex::new(BTreeMap::new());

thread_local! {
	// the command this thread runs
	static ME: std::cell::RefCell<Option<Arc<Proc>>> = const { std::cell::RefCell::new(None) };
}

fn me() -> Option<Arc<Proc>> {
	ME.with_borrow(|m| m.clone())
}

// A command's place in the table, which goes when this does
pub struct Entry(pub Arc<Proc>);

impl Entry {
	// It ignores what its parent does. The first command gets pid 1. kids is as in Proc
	pub fn new(parent: Option<&Proc>, kids: i32) -> Entry {
		static NEXT: AtomicI32 = AtomicI32::new(1);
		let pid = NEXT.fetch_add(1, Ordering::Relaxed);
		if kids == NEW_FRONT {
			set_front(pid);
		}
		let p = Arc::new(Proc {
			pid,
			group: AtomicI32::new(if kids > 0 { kids } else { parent.filter(|_| kids == 0).map_or(pid, |p| p.group.load(Ordering::Relaxed)) }),
			session: AtomicI32::new(parent.filter(|_| kids != NEW_SESSION).map_or(pid, |p| p.session.load(Ordering::Relaxed))),
			kids: AtomicI32::new(0),
			ppid: AtomicI32::new(parent.map_or(0, |p| p.pid)),
			orphan: AtomicBool::new(false),
			start: std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_nanos() as u64),
			args: Mutex::default(),
			pending: AtomicU32::new(0),
			ignored: AtomicU32::new(parent.map_or(0, |p| p.ignored.load(Ordering::Relaxed))),
			caught: AtomicU32::new(0),
			held: AtomicU32::new(parent.map_or(0, |p| p.kidheld.load(Ordering::Relaxed))),
			kidheld: AtomicU32::new(parent.map_or(0, |p| p.kidheld.load(Ordering::Relaxed))),
			why: Mutex::default(),
			nostop: AtomicBool::new(false),
			stop: Mutex::default(),
			stopped: AtomicBool::new(false),
			stopsig: AtomicI32::new(0),
			asleep: AtomicBool::new(false),
			looks: AtomicU64::new(0),
			cpu: AtomicU64::new(0),
			size: AtomicUsize::new(0),
			cwd: Mutex::default(),
			seen: Mutex::default(),
			on: Mutex::default(),
		});
		PROCS.lock().unwrap().insert(p.pid, p.clone());
		Entry(p)
	}
	// The command runs on this thread
	fn here(&self) {
		// SAFETY: it only gives this thread's handle
		self.0.on.lock().unwrap().thread = Some(unsafe { libc::pthread_self() } as usize);
		ME.set(Some(self.0.clone()));
	}
}

impl Drop for Entry {
	fn drop(&mut self) {
		let pid = self.0.pid;
		let mut t = PROCS.lock().unwrap();
		let kid = |p: &Proc| p.ppid.load(Ordering::Relaxed) == pid && !p.orphan.load(Ordering::Relaxed);
		// the groups that may have no one to look after them now
		let groups: BTreeSet<i32> = t.values().filter(|p| (p.pid == pid || kid(p)) && linked(&t, p)).map(|p| p.group.load(Ordering::Relaxed)).collect();
		t.remove(&pid);
		for p in t.values().filter(|p| kid(p)) {
			p.ppid.store(1, Ordering::Relaxed);
			p.orphan.store(true, Ordering::Relaxed);
		}
		let mut lost: Vec<Arc<Proc>> = Vec::new();
		for g in groups {
			let all = || t.values().filter(|p| p.group.load(Ordering::Relaxed) == g);
			if orphaned(&t, g) && all().any(|p| p.stopped.load(Ordering::Relaxed)) {
				lost.extend(all().cloned());
			}
		}
		drop(t);
		for p in lost {
			p.signal(HUP, Why::default());
			p.signal(CONT, Why::default());
		}
		TIMERS.0.lock().unwrap().retain(|k, _| k.0 != pid);
		crate::locks::free(crate::locks::Owner::Proc(pid), None);
		// the thread may end after this, so it can't be signalled any more
		*self.0.on.lock().unwrap() = On::default();
		// one that couldn't start goes on its parent's thread
		if me().is_some_and(|m| m.pid == pid) {
			ME.set(None);
		}
	}
}

// Notes that this command waits, while it's held
pub struct Asleep(Option<Arc<Proc>>);

impl Asleep {
	pub fn new() -> Asleep {
		let p = me();
		if let Some(p) = &p {
			p.count();
			p.asleep.store(true, Ordering::Relaxed);
		}
		Asleep(p)
	}
}

impl Drop for Asleep {
	fn drop(&mut self) {
		if let Some(p) = &self.0 {
			p.asleep.store(false, Ordering::Relaxed);
		}
	}
}

// Sends no signal, but has the thread's wait in the kernel end early
fn interrupt(t: usize) {
	extern "C" fn nothing(_: libc::c_int) {}
	static SET: std::sync::Once = std::sync::Once::new();
	// SAFETY: the handler does nothing, & without SA_RESTART it ends the wait. The caller knows the thread hasn't ended
	unsafe {
		SET.call_once(|| {
			let mut a: libc::sigaction = std::mem::zeroed();
			a.sa_sigaction = nothing as extern "C" fn(libc::c_int) as libc::sighandler_t;
			libc::sigaction(libc::SIGUSR1, &a, std::ptr::null_mut());
		});
		libc::pthread_kill(t as libc::pthread_t, libc::SIGUSR1);
	}
}

impl Proc {
	// Notes the CPU time used so far. Only from its own thread
	fn count(&self) {
		let (t, _) = times();
		self.cpu.store(t[0] + t[1], Ordering::Relaxed);
	}

	// Whether there's a signal to deal with, so a wait should end
	pub fn interrupted(&self) -> bool {
		self.pending.load(Ordering::Relaxed) & (self.caught.load(Ordering::Relaxed) | !self.held.load(Ordering::Relaxed)) != 0
	}

	// Does what the signals that came do, stopping here if one says so. Gives the one that ends the
	// command, if any. Caught ones stay until take. Only from its own thread
	pub fn look(&self) -> Option<i32> {
		// SeqCst here, in nudge & where signal adds to pending: we count a look then read pending, they add to
		// pending then read the count. One of us must see the other, or the signal is taken as seen when it was not
		self.looks.fetch_add(1, Ordering::SeqCst);
		loop {
			let p = self.pending.load(Ordering::SeqCst);
			if p & 1 << KILL != 0 {
				return Some(KILL);
			}
			let p = p & !self.caught.load(Ordering::Relaxed) & !self.held.load(Ordering::Relaxed);
			if p & STOPS != 0 {
				let held = self.stop.lock().unwrap();
				// again, as a CONT may have come since & cleared them
				let keep = self.caught.load(Ordering::Relaxed) | self.held.load(Ordering::Relaxed);
				let s = self.pending.load(Ordering::Relaxed) & STOPS & !keep;
				if s != 0 {
					self.stopsig.store(s.trailing_zeros() as i32, Ordering::Relaxed);
					self.stopped.store(true, Ordering::Release);
					self.pending.fetch_and(!STOPS | keep, Ordering::Relaxed);
				}
				drop(held);
				changed();
				if s != 0 {
					self.tell(STOPPED, s.trailing_zeros() as i32);
				}
			}
			let watch = Watch::new();
			if self.stopped.load(Ordering::Acquire) {
				if self.pending.load(Ordering::Relaxed) & 1 << KILL == 0 {
					watch.wait(None);
				}
				continue;
			}
			let p = p & !STOPS;
			return (p != 0).then(|| p.trailing_zeros() as i32);
		}
	}

	// Has its parent know that it stopped or went on, by signal n
	fn tell(&self, code: i32, n: i32) {
		let ppid = self.ppid.load(Ordering::Relaxed);
		if self.orphan.load(Ordering::Relaxed) {
			return;
		}
		if let Some(p) = after(ppid).filter(|p| p.pid == ppid && !p.nostop.load(Ordering::Relaxed)) {
			p.signal(CHLD, Why { pid: self.pid, code, status: n, over: 0 });
		}
	}

	// The next caught signal that came, or 0
	pub fn take(&self) -> i32 {
		let p = self.pending.load(Ordering::Acquire) & self.caught.load(Ordering::Relaxed);
		if p == 0 {
			return 0;
		}
		let n = p.trailing_zeros();
		self.pending.fetch_and(!(1 << n), Ordering::Relaxed);
		n as i32
	}

	// What's done with signal n from now on: 0 what it does by default, 1 nothing, 2 it's caught, & 3 for CHLD, only when
	// a command ends. Gives what was
	pub fn set(&self, n: i32, how: i32) -> i32 {
		let b = 1 << n;
		let old = if self.ignored.load(Ordering::Relaxed) & b != 0 {
			1
		} else if self.caught.load(Ordering::Relaxed) & b != 0 {
			if n == CHLD && self.nostop.load(Ordering::Relaxed) { 3 } else { 2 }
		} else {
			0
		};
		if n != KILL && n != STOP {
			let put = |m: &AtomicU32, on: bool| if on { m.fetch_or(b, Ordering::Relaxed) } else { m.fetch_and(!b, Ordering::Relaxed) };
			put(&self.ignored, how == 1);
			if n == CHLD {
				self.nostop.store(how == 3, Ordering::Relaxed);
			}
			put(&self.caught, how >= 2);
			if how == 1 || how == 0 && NOTHING & b != 0 {
				self.pending.fetch_and(!b, Ordering::Relaxed);
			}
		}
		old
	}

	// The program is replaced by exec: what it caught isn't any more, & its timers go, but for alarm's
	pub fn uncatch(&self) {
		self.caught.store(0, Ordering::Relaxed);
		self.pending.fetch_and(!NOTHING, Ordering::Relaxed);
		TIMERS.0.lock().unwrap().retain(|k, _| k.0 != self.pid || k.1 == 0);
	}

	// Has the signals in m wait while they aren't caught, or with kids only for the commands it starts. Gives what was
	// so for itself
	pub fn hold(&self, m: u32, kids: bool) -> u32 {
		let m = m & !(1 | 1 << KILL | 1 << STOP);
		self.kidheld.store(m, Ordering::Relaxed);
		if kids { self.held.load(Ordering::Relaxed) } else { self.held.swap(m, Ordering::Relaxed) }
	}

	// Has the command look for signals, wherever it is: in wasm, or waiting for a pipe, a command, a time or
	// the kernel. It may just be about to wait, so it's told again until it has looked. One that's
	// in our own code for longer, as when compiling, does so once it's done
	fn nudge(&self) {
		let was = self.looks.load(Ordering::SeqCst);
		for i in 0..20 {
			crate::tick();
			changed();
			let pipe = {
				let on = self.on.lock().unwrap();
				if let Some(t) = on.thread {
					interrupt(t);
				}
				on.pipe.clone()
			};
			if let Some(p) = pipe {
				let _s = p.s.lock().unwrap();
				p.cv.notify_all();
			}
			if self.await_look(was, 50 << i.min(5)) {
				return;
			}
		}
	}

	// Waits up to us for a look since was. True also when the command has ended or is stopped
	fn await_look(&self, was: u64, us: u64) -> bool {
		let t = std::time::Instant::now();
		loop {
			if self.looks.load(Ordering::Acquire) != was || self.stopped.load(Ordering::Acquire) || self.on.lock().unwrap().thread.is_none() {
				return true;
			}
			if t.elapsed().as_micros() as u64 >= us {
				return false;
			}
			std::thread::yield_now();
		}
	}

	// Sends signal n
	pub fn signal(&self, n: i32, why: Why) {
		self.signal_with(n, why, || ());
	}

	// The same, with f called once it's pending but before anyone can take why's lock & look
	fn signal_with(&self, n: i32, why: Why, f: impl FnOnce()) {
		let b = 1 << n;
		if n == CONT {
			let held = self.stop.lock().unwrap();
			self.pending.fetch_and(!STOPS, Ordering::Relaxed);
			let was = self.stopped.swap(false, Ordering::AcqRel);
			if was {
				self.stopsig.store(CONT, Ordering::Relaxed);
			}
			drop(held);
			changed();
			if was {
				self.tell(CONTINUED, CONT);
			}
		} else if STOPS & b != 0 {
			self.pending.fetch_and(!(1 << CONT), Ordering::Relaxed);
		}
		let caught = self.caught.load(Ordering::Relaxed) & b != 0;
		if self.ignored.load(Ordering::Relaxed) & b != 0 || NOTHING & b != 0 && !caught {
			return f();
		}
		let mut last = self.why.lock().unwrap();
		if self.pending.load(Ordering::Relaxed) & b == 0 {
			last[n as usize] = why;
		} else if why.code == TIMER && last[n as usize].code == TIMER && last[n as usize].status == why.status {
			let o = &mut last[n as usize].over;
			*o = o.saturating_add(1).saturating_add(why.over);
		}
		// SeqCst, as look says
		self.pending.fetch_or(b, Ordering::SeqCst);
		f();
		drop(last);
		if n == KILL {
			// a stopped command waits for a change
			changed();
		}
		// our own is looked for when the call to send it ends
		if me().is_none_or(|m| m.pid != self.pid) {
			self.nudge();
		}
	}

	// A command it started ended, which tell lets it know of. One that sees the CHLD first can lock why, & then it knows
	pub fn lost(&self, pid: i32, how: Ended, tell: impl FnOnce()) {
		let (code, status) = if how.1 != 0 { (KILLED, how.1) } else { (EXITED, how.0) };
		self.signal_with(CHLD, Why { pid, code, status, over: 0 }, tell);
		changed();
	}

	// R running, S waiting or T stopped, & its CPU time
	pub fn state(&self) -> (u8, u64) {
		let busy = if me().is_some_and(|m| m.pid == self.pid) {
			self.count();
			true
		} else if self.stopped.load(Ordering::Relaxed) || self.asleep.load(Ordering::Relaxed) {
			false
		} else {
			// it notes its time when it looks
			let was = self.looks.load(Ordering::Relaxed);
			crate::tick();
			self.await_look(was, 2000)
		};
		let c = if self.stopped.load(Ordering::Relaxed) { b'T' } else if busy { b'R' } else { b'S' };
		(c, self.cpu.load(Ordering::Relaxed))
	}
}

// Called in each running command after a tick. Gives the signal that ends it, if any
pub fn ticked() -> Option<i32> {
	let p = me()?;
	p.count();
	p.look()
}

// The first command with this pid or a higher one
pub fn after(pid: i32) -> Option<Arc<Proc>> {
	PROCS.lock().unwrap().range(pid..).next().map(|(_, p)| p.clone())
}

// Puts p in group g: its own, or one its session has
pub fn set_group(p: &Proc, g: i32) -> bool {
	let t = PROCS.lock().unwrap();
	let s = p.session.load(Ordering::Relaxed);
	let ok = s != p.pid && (g == p.pid || t.values().any(|o| o.group.load(Ordering::Relaxed) == g && o.session.load(Ordering::Relaxed) == s));
	if ok {
		p.group.store(g, Ordering::Relaxed);
	}
	ok
}

// Gives p a session & a group of its own. One that leads a group can't have that
pub fn new_session(p: &Proc) -> bool {
	let t = PROCS.lock().unwrap();
	if t.values().any(|o| o.group.load(Ordering::Relaxed) == p.pid) {
		return false;
	}
	p.group.store(p.pid, Ordering::Relaxed);
	p.session.store(p.pid, Ordering::Relaxed);
	true
}

struct Timer {
	sig: i32,
	// when it's next up, by clock 1, & ns from then to each next time, or 0
	at: u64,
	every: u64,
}

// by pid & number
static TIMERS: (Mutex<BTreeMap<(i32, i32), Timer>>, Condvar) = (Mutex::new(BTreeMap::new()), Condvar::new());

// Sets p's timer id: at time `at` it sends signal sig, or nothing with 0. With at 0 it's off, & less leaves it as it is.
// Gives how long it had left in ns, 0 when it was off, & its every
pub fn timer(p: &Proc, id: i32, sig: i32, at: i64, every: u64) -> std::io::Result<[u64; 2]> {
	static THREAD: Mutex<bool> = Mutex::new(false);
	let mut on = THREAD.lock().unwrap();
	if at > 0 && !*on {
		std::thread::Builder::new().stack_size(64 << 10).spawn(timers)?;
		*on = true;
	}
	drop(on);
	let mut t = TIMERS.0.lock().unwrap();
	let now = clock(1);
	let old = t.get(&(p.pid, id)).map_or([0; 2], |t| [t.at.saturating_sub(now).max(1), t.every]);
	if at == 0 {
		t.remove(&(p.pid, id));
	} else if at > 0 {
		// any faster & it would do nothing else
		let every = if every == 0 { 0 } else { every.max(100_000) };
		t.insert((p.pid, id), Timer { sig, at: at as u64, every });
		TIMERS.1.notify_one();
	}
	Ok(old)
}

// The thread that waits for all timers
fn timers() {
	let mut t = TIMERS.0.lock().unwrap();
	loop {
		let now = clock(1);
		let Some((&(pid, id), next)) = t.iter_mut().min_by_key(|(_, t)| t.at) else {
			t = TIMERS.1.wait(t).unwrap();
			continue;
		};
		if next.at > now {
			let left = std::time::Duration::from_nanos(next.at - now);
			t = TIMERS.1.wait_timeout(t, left).unwrap().0;
			continue;
		}
		let sig = next.sig;
		let mut over = 0;
		if next.every == 0 {
			t.remove(&(pid, id));
		} else {
			over = (now - next.at) / next.every;
			next.at += (over + 1) * next.every;
		}
		drop(t);
		if sig != 0 && let Some(p) = after(pid).filter(|p| p.pid == pid) {
			// 0 is alarm's
			p.signal(sig, if id == 0 { Why::default() } else { Why { pid, code: TIMER, status: id, over: over.min(i32::MAX as u64) as i32 } });
		}
		t = TIMERS.0.lock().unwrap();
	}
}

// Whether p is top or one it started, or one those started, while the ones between still run
fn under(t: &BTreeMap<i32, Arc<Proc>>, p: &Proc, top: i32) -> bool {
	let mut at = p.pid;
	while at > top {
		let Some(p) = t.get(&at) else { return false };
		at = p.ppid.load(Ordering::Relaxed);
	}
	at == top
}

// Sends signal n, or with 0 only looks whether it could be. pid 0 is from & all it started, -1 all
// but from & the first, & other negative ones are -pid, its group & all it started. False when there's none
pub fn kill(from: &Proc, pid: i32, n: i32) -> bool {
	let to: Vec<Arc<Proc>> = {
		let t = PROCS.lock().unwrap();
		let want = |p: &Proc| match pid {
			-1 => p.pid != 1 && p.pid != from.pid,
			0 => under(&t, p, from.pid),
			_ if pid < 0 => pid != i32::MIN && (p.group.load(Ordering::Relaxed) == -pid || under(&t, p, -pid)),
			_ => p.pid == pid,
		};
		// parents first, so a shell doesn't go on with its next command
		t.values().filter(|p| want(p)).cloned().collect()
	};
	if n != 0 {
		for p in &to {
			p.signal(n, Why { pid: from.pid, ..Why::default() });
		}
	}
	!to.is_empty()
}

// Has ^C, ^\ & ^Z on the terminal signal the group in front. With none ^C & ^\ go to all commands of the first session, & a shell has
// those it runs in the background ignore them. A change of the terminal's size is a WINCH for the same ones.
// HUP & TERM for waxhost itself go to all commands first, so an editor can save its text.
// Called before there are other threads, as they're to leave these signals to the one made here
pub fn keys() {
	// SAFETY: set is made by sigemptyset
	unsafe {
		let mut set: libc::sigset_t = std::mem::zeroed();
		libc::sigemptyset(&mut set);
		for n in [INT, QUIT, TSTP, WINCH] {
			libc::sigaddset(&mut set, n);
		}
		for n in [HUP, TERM] {
			// under nohup it stays ignored
			let mut a: libc::sigaction = std::mem::zeroed();
			libc::sigaction(n, std::ptr::null(), &mut a);
			if !waxos() && a.sa_sigaction != libc::SIG_IGN {
				libc::sigaddset(&mut set, n);
			}
		}
		libc::pthread_sigmask(libc::SIG_BLOCK, &set, std::ptr::null_mut());
		let _ = std::thread::Builder::new().stack_size(64 << 10).spawn(move || {
			loop {
				let mut n = 0;
				if libc::sigwait(&set, &mut n) != 0 {
					return;
				}
				if n == HUP || n == TERM {
					end_all(n);
					libc::pthread_sigmask(libc::SIG_UNBLOCK, &set, std::ptr::null_mut());
					libc::raise(n);
				}
				let front = FRONT.load(Ordering::Relaxed);
				if n == TSTP && front == 0 {
					// nothing here could go on with it, so Linux stops waxhost
					if !waxos() {
						libc::raise(libc::SIGSTOP);
					}
					continue;
				}
				let to: Vec<_> = PROCS.lock().unwrap().values().filter(|p| if front == 0 { p.session.load(Ordering::Relaxed) == 1 } else { p.group.load(Ordering::Relaxed) == front }).cloned().collect();
				for p in to {
					p.signal(n, Why::default());
				}
			}
		});
	}
}

// Sends n to all commands & gives them 3 seconds to end. The first is last, as waxhost ends with it
fn end_all(n: i32) {
	let to: Vec<_> = PROCS.lock().unwrap().values().filter(|p| p.pid != 1).cloned().collect();
	for p in to {
		p.signal(n, Why::default());
		// one that's stopped has to run to end
		p.signal(CONT, Why::default());
	}
	let t = std::time::Instant::now();
	while t.elapsed().as_millis() < 3000 && PROCS.lock().unwrap().keys().any(|p| *p != 1) {
		std::thread::sleep(std::time::Duration::from_millis(5));
	}
	let first = PROCS.lock().unwrap().get(&1).cloned();
	if let Some(p) = first {
		p.signal(n, Why::default());
		while t.elapsed().as_millis() < 3000 && PROCS.lock().unwrap().contains_key(&1) {
			std::thread::sleep(std::time::Duration::from_millis(5));
		}
	}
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

// Starts a command on a thread of its own. done gets how it ended
// & its times, with those of the commands it waited for
pub fn spawn(words: Vec<OsString>, cx: Ctx, done: impl FnOnce(Ended, Times) + Send + 'static) -> std::io::Result<()> {
	let mut job: Job = Box::new(move || {
		KIDS.set([0; 2]);
		BEFORE.set(thread_times());
		cx.entry.here();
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
