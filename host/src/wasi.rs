// Runs WASI preview1 programs: $WAXBIN/NAME, wasm started at _start, or scripts with #!.
// Only the calls simple tools need. Paths are plain host paths: a relative path is
// relative to the current dir, whichever dir fd it's opened from.
// Each program has its own current dir, which relative paths start from.
// The waxos module adds what WASI lacks: spawn, wait, pipe & chdir for a shell, & making
// modules at run time, for compilers & language runtimes
use crate::Exit;
use crate::proc::{Ctx, Fd, Kids, Open, Seen};
use std::collections::{BTreeMap, BTreeSet};
use std::ffi::{OsStr, OsString};
use std::fs::{File, OpenOptions};
use std::io::{IsTerminal, Read, Seek, SeekFrom};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::os::unix::fs::FileExt;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};
use wasmtime::{AsContextMut, Caller, Engine, Extern, ExternType, Func, Global, GlobalType, Instance, Linker, Memory, Module, Mutability, Result, Store, Val, ValType};

// spawn's fds are less than this
const MAXFD: i32 = 1024;

struct Wasi {
	args: Vec<OsString>,
	env: Vec<OsString>,
	// the current dir, always a whole path
	cwd: PathBuf,
	// the permission bits new files leave out
	umask: u32,
	entry: crate::proc::Entry,
	fds: Vec<Option<Fd>>,
	// the fds our parent gave us that are still open. Commands we start get them too
	given: BTreeSet<usize>,
	// the program's exported memory, set once it's made
	mem: Option<Memory>,
	// commands it started
	kids: Kids,
	// set by exec: the args, environment & fds of the program that takes this one's place
	next: Option<Start>,
	// modules, their errors & instances made with waxos calls. Handle h is objs[h - 1]
	objs: Vec<Option<Obj>>,
	// the instance making the system call now, if known
	cur: Option<Instance>,
	limit: Limit,
}

// The most a command's memories, tables & GC heap can hold together
const MOST: usize = 512 << 20;

struct Limit {
	held: usize,
	// whose size this is
	of: Arc<crate::proc::Proc>,
}

impl Limit {
	// Whether from bytes can become to. Growing moves a memory, so the new one has to fit beside the old
	fn grow(&mut self, from: usize, to: usize) -> bool {
		let held = self.held.saturating_add(to.saturating_sub(from));
		if held > MOST || !crate::proc::room(to) {
			return false;
		}
		self.held = held;
		self.of.size.store(held, std::sync::atomic::Ordering::Relaxed);
		true
	}
}

// memory.grow gives -1 when these say no
impl wasmtime::ResourceLimiter for Limit {
	fn memory_growing(&mut self, from: usize, to: usize, max: Option<usize>) -> Result<bool> {
		Ok(max.is_none_or(|m| to <= m) && self.grow(from, to))
	}
	fn table_growing(&mut self, from: usize, to: usize, max: Option<usize>) -> Result<bool> {
		// an entry is a pointer
		Ok(max.is_none_or(|m| to <= m) && self.grow(from.saturating_mul(8), to.saturating_mul(8)))
	}
}

enum Obj {
	Mod(Module),
	Err(String),
	// an instance & its first exported memory
	Inst(Instance, Option<Memory>),
}

// Import modules the system gives. Others come from instances, see link
const SYSTEM: [&str; 3] = ["wasi_snapshot_preview1", "waxos", "math"];

// WASI errno values
const EAGAIN: i32 = 6;
const EBADF: i32 = 8;
const ECHILD: i32 = 12;
const ENOENT: i32 = 44;
const EINTR: i32 = 27;
const EINVAL: i32 = 28;
const ESRCH: i32 = 71;
const EFAULT: i32 = 21;
const EIO: i32 = 29;
const ENOTDIR: i32 = 54;
const ENOTSUP: i32 = 58;
const ENOTTY: i32 = 59;
const ESPIPE: i32 = 70;

fn errno(e: &std::io::Error) -> i32 {
	if e.kind() == std::io::ErrorKind::BrokenPipe {
		return 64;
	}
	// Linux errno to WASI errno
	match e.raw_os_error().unwrap_or(0) {
		1 => 63,
		2 => 44,
		9 => EBADF,
		13 => 2,
		17 => 20,
		20 => ENOTDIR,
		21 => 31,
		22 => EINVAL,
		27 => 22,
		28 => 51,
		16 => 10,
		18 => 75,
		30 => 69,
		36 => 37,
		38 => 52,
		39 => 55,
		40 => 32,
		95 => ENOTSUP,
		_ => EIO,
	}
}

// Deals with signals that came. An error ends the program, by one that does that.
// Gives whether a caught one is left, for the call to end with EINTR
fn signals(c: &mut Caller<Wasi>) -> Result<bool> {
	let p = &c.data().entry.0;
	if let Some(n) = p.look() {
		return Err(Exit(128 + n).into());
	}
	Ok(p.interrupted())
}

fn eintr(e: &std::io::Error) -> bool {
	e.kind() == std::io::ErrorKind::Interrupted
}

fn mem(c: &mut Caller<Wasi>) -> Result<Memory> {
	match c.data().mem {
		Some(m) => Ok(m),
		None => wasmtime::bail!("program exports no memory"),
	}
}

fn bytes(c: &mut Caller<Wasi>, p: i32, n: i32) -> Result<Vec<u8>> {
	let (b, _) = slice(c, p, n)?;
	let mut v = space(b.len())?;
	v.copy_from_slice(b);
	Ok(v)
}

// n zero bytes, or an error when there's no memory for them. vec! would end waxhost
fn space(n: usize) -> Result<Vec<u8>> {
	let mut v = Vec::new();
	if v.try_reserve_exact(n).is_err() {
		wasmtime::bail!("out of memory");
	}
	v.resize(n, 0);
	Ok(v)
}

// The n bytes at p in the program's memory, & our own data
fn slice<'a>(c: &'a mut Caller<Wasi>, p: i32, n: i32) -> Result<(&'a mut [u8], &'a mut Wasi)> {
	let m = mem(c)?;
	let (d, w) = m.data_and_store_mut(c);
	let p = p as u32 as usize;
	match d.get_mut(p..p + n as u32 as usize) {
		Some(b) => Ok((b, w)),
		None => wasmtime::bail!("out of bounds memory access"),
	}
}

fn put(c: &mut Caller<Wasi>, p: i32, b: &[u8]) -> Result<()> {
	let m = mem(c)?;
	m.write(c, p as u32 as usize, b)?;
	Ok(())
}

fn put32(c: &mut Caller<Wasi>, p: i32, v: u32) -> Result<()> {
	put(c, p, &v.to_le_bytes())
}

fn put64(c: &mut Caller<Wasi>, p: i32, v: u64) -> Result<()> {
	put(c, p, &v.to_le_bytes())
}

// The (ptr, len) pairs of an iovec list
fn iovs(c: &mut Caller<Wasi>, p: i32, n: i32) -> Result<Vec<(i32, i32)>> {
	let Some(len) = (n as u32).checked_mul(8) else { wasmtime::bail!("out of bounds memory access") };
	let b = bytes(c, p, len as i32)?;
	Ok(b.chunks(8)
		.map(|v| (i32::from_le_bytes(v[0..4].try_into().unwrap()), i32::from_le_bytes(v[4..8].try_into().unwrap())))
		.collect())
}

// the most one read or write moves, as on Linux. The program asks again for the rest
const MAXIO: usize = i32::MAX as usize;

// Writes an iovec list with f, which gets the bytes & how many went before them. Puts the count at res
fn gather(c: &mut Caller<Wasi>, iv: i32, n: i32, res: i32, f: impl Fn(&Wasi, &[u8], usize) -> Option<std::io::Result<usize>>) -> Result<i32> {
	let v = iovs(c, iv, n)?;
	let total = v.iter().fold(0usize, |t, &(_, len)| t.saturating_add(len as u32 as usize));
	let mut done = 0;
	if v.len() != 1 && total <= crate::proc::PIPE_SIZE {
		// few bytes go as one write, so a pipe's reader gets them together
		let mut all = Vec::new();
		for (p, len) in v {
			all.extend_from_slice(slice(c, p, len)?.0);
		}
		loop {
			match f(c.data(), &all, 0) {
				None => return Ok(EBADF),
				Some(Err(e)) if eintr(&e) => {
					if signals(c)? {
						return Ok(EINTR);
					}
				}
				Some(Err(e)) => return Ok(errno(&e)),
				Some(Ok(k)) => {
					done = k;
					break;
				}
			}
		}
	} else {
		for (p, len) in v {
			let r = loop {
				let (b, w) = slice(c, p, len)?;
				let want = b.len().min(MAXIO - done);
				match f(w, &b[..want], done) {
					Some(Err(e)) if done == 0 && eintr(&e) => {
						if signals(c)? {
							return Ok(EINTR);
						}
					}
					r => break r,
				}
			};
			match r {
				None => return Ok(EBADF),
				Some(Err(e)) if done == 0 => return Ok(errno(&e)),
				Some(Err(_)) => break,
				Some(Ok(k)) => {
					done += k;
					if k < len as u32 as usize {
						break;
					}
				}
			}
		}
	}
	put32(c, res, done as u32)?;
	Ok(0)
}

// Reads to an iovec list with f, which gets where to & how many came before. Puts the count at res
fn scatter(c: &mut Caller<Wasi>, iv: i32, n: i32, res: i32, f: impl Fn(&Wasi, &mut [u8], usize) -> Option<std::io::Result<usize>>) -> Result<i32> {
	let mut done = 0;
	for (p, len) in iovs(c, iv, n)? {
		let r = loop {
			let (b, w) = slice(c, p, len)?;
			let want = b.len().min(MAXIO - done);
			match f(w, &mut b[..want], done) {
				Some(Err(e)) if done == 0 && eintr(&e) => {
					if signals(c)? {
						return Ok(EINTR);
					}
				}
				r => break r,
			}
		};
		match r {
			None => return Ok(EBADF),
			Some(Err(e)) if done == 0 => return Ok(errno(&e)),
			Some(Err(_)) => break,
			Some(Ok(k)) => {
				done += k;
				// a short read ends it, as readv does
				if k < len as u32 as usize {
					break;
				}
			}
		}
	}
	put32(c, res, done as u32)?;
	Ok(0)
}

fn path(c: &mut Caller<Wasi>, dir: i32, p: i32, n: i32) -> Result<std::result::Result<PathBuf, i32>> {
	let name = OsString::from_vec(bytes(c, p, n)?);
	Ok(match c.data().fds.get(dir as usize) {
		Some(Some(Fd::Pre(base))) => Ok(pre(c.data(), base).join(name)),
		Some(Some(Fd::Dir(base))) => Ok(base.join(name)),
		Some(Some(_)) => Err(ENOTDIR),
		_ => Err(EBADF),
	})
}

// A preopened dir's path: "." is the current dir
fn pre(w: &Wasi, d: &str) -> PathBuf {
	if d == "." { w.cwd.clone() } else { PathBuf::from(d) }
}

// p made whole from dir, with . & .. taken out by the text alone
fn absolute(dir: &std::path::Path, p: &OsStr) -> PathBuf {
	use std::path::Component;
	let mut r = PathBuf::from("/");
	for c in dir.join(p).components() {
		match c {
			Component::ParentDir => {
				r.pop();
			}
			Component::Normal(n) => r.push(n),
			_ => {}
		}
	}
	r
}

// A list of strings as args_get & environ_get give them: pointers, then the text
fn strings(c: &mut Caller<Wasi>, list: &[OsString], ptrs: i32, buf: i32) -> Result<i32> {
	let mut at = buf;
	for (i, s) in list.iter().enumerate() {
		put32(c, ptrs + 4 * i as i32, at as u32)?;
		let mut b = s.as_bytes().to_vec();
		b.push(0);
		put(c, at, &b)?;
		at += b.len() as i32;
	}
	Ok(0)
}

fn sizes(c: &mut Caller<Wasi>, list: &[OsString], count: i32, size: i32) -> Result<i32> {
	put32(c, count, list.len() as u32)?;
	put32(c, size, list.iter().map(|s| s.len() as u32 + 1).sum())?;
	Ok(0)
}

const FT_DIR: u8 = 3;
const FT_FILE: u8 = 4;
const FT_CHAR: u8 = 2;
const FT_LINK: u8 = 7;

// WASI's file type. It has none for a fifo: waxos.stat gives the whole mode
fn ftype(t: std::fs::FileType) -> u8 {
	use std::os::unix::fs::FileTypeExt;
	if t.is_dir() {
		FT_DIR
	} else if t.is_file() {
		FT_FILE
	} else if t.is_symlink() {
		FT_LINK
	} else if t.is_char_device() {
		FT_CHAR
	} else if t.is_block_device() {
		1
	} else if t.is_socket() {
		6
	} else {
		0
	}
}

fn filetype(m: &std::fs::Metadata) -> u8 {
	ftype(m.file_type())
}

fn cpath(p: &std::path::Path) -> std::ffi::CString {
	std::ffi::CString::new(p.as_os_str().as_bytes()).unwrap_or_default()
}

// gives 0, or the WASI errno for the last libc error, given libc's result
fn libc_errno(r: i32) -> i32 {
	if r == 0 { 0 } else { errno(&std::io::Error::last_os_error()) }
}

// utimensat on path, or on fd when path is None. flags as WASI's fstflags:
// 1 atime is given, 2 atime is now, 4 mtime is given, 8 mtime is now
fn set_times(fd: Option<&File>, path: Option<&std::path::Path>, follow: bool, at: i64, mt: i64, flags: i32) -> i32 {
	let one = |given: i32, now: i32, ns: i64| {
		if flags & now != 0 {
			libc::timespec { tv_sec: 0, tv_nsec: libc::UTIME_NOW }
		} else if flags & given != 0 {
			libc::timespec { tv_sec: ns.div_euclid(1_000_000_000), tv_nsec: ns.rem_euclid(1_000_000_000) }
		} else {
			libc::timespec { tv_sec: 0, tv_nsec: libc::UTIME_OMIT }
		}
	};
	let ts = [one(1, 2, at), one(4, 8, mt)];
	let r = match (fd, path) {
		(Some(f), _) => {
			use std::os::fd::AsRawFd;
			unsafe { libc::futimens(f.as_raw_fd(), ts.as_ptr()) }
		}
		(None, Some(p)) => {
			let c = cpath(p);
			unsafe { libc::utimensat(libc::AT_FDCWD, c.as_ptr(), ts.as_ptr(), if follow { 0 } else { libc::AT_SYMLINK_NOFOLLOW }) }
		}
		_ => return EBADF,
	};
	libc_errno(r)
}

// A 64 byte filestat
fn filestat(c: &mut Caller<Wasi>, p: i32, m: &std::fs::Metadata) -> Result<i32> {
	use std::os::unix::fs::MetadataExt;
	let mut b = [0u8; 64];
	b[8..16].copy_from_slice(&m.ino().to_le_bytes());
	b[16] = filetype(m);
	b[24..32].copy_from_slice(&m.nlink().to_le_bytes());
	b[32..40].copy_from_slice(&m.size().to_le_bytes());
	let ns = |s: i64, n: i64| (s as u64).wrapping_mul(1_000_000_000).wrapping_add(n as u64).to_le_bytes();
	b[40..48].copy_from_slice(&ns(m.atime(), m.atime_nsec()));
	b[48..56].copy_from_slice(&ns(m.mtime(), m.mtime_nsec()));
	b[56..64].copy_from_slice(&ns(m.ctime(), m.ctime_nsec()));
	put(c, p, &b)?;
	Ok(0)
}

// The time in ns: clock 0 is since 1970, the others since the first call
fn clock(id: i32) -> u64 {
	if id == 0 {
		std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_nanos() as u64)
	} else {
		static START: OnceLock<std::time::Instant> = OnceLock::new();
		START.get_or_init(std::time::Instant::now).elapsed().as_nanos() as u64
	}
}

// The file at fd, or why it can't be read or written at an offset
fn file(w: &Wasi, fd: i32) -> std::result::Result<Arc<Open>, i32> {
	match w.fds.get(fd as usize) {
		Some(Some(Fd::File(f))) => Ok(f.clone()),
		Some(Some(_)) => Err(ESPIPE),
		_ => Err(EBADF),
	}
}

// The real fd of the terminal that fd is, if it's one
fn tty(w: &Wasi, fd: i32) -> Option<i32> {
	use std::os::fd::AsRawFd;
	match w.fds.get(fd as usize)?.as_ref()? {
		Fd::Std(n) if crate::proc::std_tty(*n) => Some(*n),
		Fd::File(f) => f.try_lock().ok().filter(|f| f.is_terminal()).map(|f| f.as_raw_fd()),
		_ => None,
	}
}

// What poll waits for
enum Src {
	Bad(i32),
	// a time on clock 1
	Time(u64),
	Pipe(crate::proc::End),
	// waxhost's own stdin, stdout or stderr, & poll's events
	Std(i32, i16),
	File(Arc<Open>, i16),
	// a command we started, or any with -1
	Child(i32),
}

fn source(w: &Wasi, fd: i32, write: bool) -> Src {
	let ev = if write { libc::POLLOUT } else { libc::POLLIN };
	match (w.fds.get(fd as usize).and_then(|f| f.as_ref()), write) {
		(Some(Fd::Pre(_) | Fd::Dir(_)), _) => Src::Bad(ENOTSUP),
		(Some(Fd::Std(n)), _) if (*n > 0) == write || !write && crate::proc::std_tty(*n) => Src::Std(*n, ev),
		(Some(Fd::File(f)), _) => Src::File(f.clone(), ev),
		(Some(Fd::PipeR(p)), false) | (Some(Fd::PipeW(p)), true) => Src::Pipe(p.clone()),
		_ => Src::Bad(EBADF),
	}
}

// poll_oneoff(subs, events, n, res): waits until one of n subscriptions is ready, then puts an event
// for each that is, & how many at res. Dirs give ENOTSUP. With kids, as waxos.poll has it, there's also
// type 3: a command we started has ended, with its pid where the fd goes, or -1 for any
fn poll(c: &mut Caller<Wasi>, subs: i32, events: i32, n: i32, res: i32, kids: bool) -> Result<i32> {
	if n == 0 {
		return Ok(EINVAL);
	}
	let Some(len) = (n as u32).checked_mul(48) else { return Ok(EINVAL) };
	let b = bytes(c, subs, len as i32)?;
	let u64_at = |s: &[u8], i: usize| u64::from_le_bytes(s[i..i + 8].try_into().unwrap());
	// for each: its user data, type & what it waits for
	let mut all = Vec::new();
	for s in b.chunks(48) {
		// a subscription: user data u64, type u8, then at 16 the clock's id u32, or the fd
		let id = i32::from_le_bytes(s[16..20].try_into().unwrap());
		let src = match s[8] {
			// at 24 the time u64, & at 40 flags u16: 1 when it's a time on the clock, not from now
			0 if !(0..4).contains(&id) => Src::Bad(EINVAL),
			0 => {
				let t = u64_at(s, 24);
				let wait = if s[40] & 1 != 0 { t.saturating_sub(clock(id)) } else { t };
				Src::Time(clock(1).saturating_add(wait))
			}
			t @ (1 | 2) => source(c.data(), id, t == 2),
			3 if kids => Src::Child(id),
			_ => return Ok(EINVAL),
		};
		all.push((u64_at(s, 0), s[8], src));
	}
	// for each that's ready: its error, how many bytes can move & 1 if the other end is gone
	let mut ready: Vec<Option<(i32, usize, bool)>> = vec![None; all.len()];
	loop {
		let watch = crate::proc::Watch::new();
		if c.data().entry.0.interrupted() && signals(c)? {
			return Ok(EINTR);
		}
		c.data_mut().kids.reap();
		let w = c.data();
		let now = clock(1);
		// ns until the first time is up
		let mut left = u64::MAX;
		// fds to ask the kernel about, & whose they are
		let mut raw: Vec<libc::pollfd> = Vec::new();
		let mut whose = Vec::new();
		// whether something may change that the kernel can't tell us of
		let mut ours = false;
		for (i, (_, _, src)) in all.iter().enumerate() {
			ready[i] = match src {
				Src::Bad(e) => Some((*e, 0, false)),
				Src::Time(t) if *t <= now => Some((0, 0, false)),
				Src::Time(t) => {
					left = left.min(t - now);
					None
				}
				Src::Pipe(p) => {
					ours = true;
					p.ready().map(|(n, gone)| (0, n, gone))
				}
				Src::Child(p) => {
					ours = true;
					if if *p < 0 { !w.kids.done.is_empty() } else { w.kids.done.contains_key(p) } {
						Some((0, 0, false))
					} else if if *p < 0 { w.kids.live.is_empty() } else { !w.kids.live.contains(p) } {
						Some((ECHILD, 0, false))
					} else {
						None
					}
				}
				Src::Std(fd, ev) => {
					raw.push(libc::pollfd { fd: *fd, events: *ev, revents: 0 });
					whose.push(i);
					None
				}
				Src::File(f, ev) => {
					// another command waiting to read it holds the lock, so it isn't ready
					if let Ok(f) = f.try_lock() {
						use std::os::fd::AsRawFd;
						raw.push(libc::pollfd { fd: f.as_raw_fd(), events: *ev, revents: 0 });
						whose.push(i);
					} else {
						ours = true;
						left = left.min(10_000_000);
					}
					None
				}
			};
		}
		let some = ready.iter().any(Option::is_some);
		if !some {
			// show what's written so far, as a read of stdin does
			crate::proc::flush();
		}
		if !raw.is_empty() {
			let ms = match left.div_ceil(1_000_000).min(i32::MAX as u64) as i32 {
				_ if some => 0,
				// the kernel can't wait for both its fds & our pipes, so look again often
				t if ours => t.min(10),
				_ if left == u64::MAX => -1,
				t => t,
			};
			let _s = (ms != 0).then(crate::proc::Asleep::new);
			// SAFETY: raw is a list of that many pollfds
			let n = unsafe { libc::poll(raw.as_mut_ptr(), raw.len() as libc::nfds_t, ms) };
			for (r, i) in raw.iter().zip(&whose) {
				// after an error, as when a signal comes, there's nothing in revents
				if n > 0 && r.revents != 0 {
					let e = if r.revents & libc::POLLNVAL != 0 { EBADF } else { 0 };
					ready[*i] = Some((e, 0, r.revents & libc::POLLHUP != 0));
				}
			}
		} else if !some {
			watch.wait((left != u64::MAX).then(|| std::time::Duration::from_nanos(left)));
		}
		if ready.iter().any(Option::is_some) {
			break;
		}
	}
	// an event: user data u64, error u16, type u8, then at 16 how many bytes u64 & flags u16
	let mut out = Vec::new();
	for ((data, ty, _), r) in all.iter().zip(&ready) {
		let Some((err, n, gone)) = r else { continue };
		let mut e = [0u8; 32];
		e[..8].copy_from_slice(&data.to_le_bytes());
		e[8..10].copy_from_slice(&(*err as u16).to_le_bytes());
		e[10] = *ty;
		e[16..24].copy_from_slice(&(*n as u64).to_le_bytes());
		e[24] = *gone as u8;
		out.extend(e);
	}
	put(c, events, &out)?;
	put32(c, res, out.len() as u32 / 32)?;
	Ok(0)
}

// The system's imports, made once & shared by all commands, as there's one engine
fn system(engine: &Engine) -> &'static Linker<Wasi> {
	static SYS: OnceLock<Linker<Wasi>> = OnceLock::new();
	// it only fails when a name is defined twice
	SYS.get_or_init(|| linker(engine).expect("system imports"))
}

fn linker(engine: &Engine) -> Result<Linker<Wasi>> {
	let mut l = Linker::new(engine);
	let m = "wasi_snapshot_preview1";
	l.func_wrap(m, "args_sizes_get", |mut c: Caller<Wasi>, n: i32, s: i32| {
		let a = c.data().args.clone();
		sizes(&mut c, &a, n, s)
	})?;
	l.func_wrap(m, "args_get", |mut c: Caller<Wasi>, p: i32, b: i32| {
		let a = c.data().args.clone();
		strings(&mut c, &a, p, b)
	})?;
	l.func_wrap(m, "environ_sizes_get", |mut c: Caller<Wasi>, n: i32, s: i32| {
		let a = c.data().env.clone();
		sizes(&mut c, &a, n, s)
	})?;
	l.func_wrap(m, "environ_get", |mut c: Caller<Wasi>, p: i32, b: i32| {
		let a = c.data().env.clone();
		strings(&mut c, &a, p, b)
	})?;
	l.func_wrap(m, "proc_exit", |_: Caller<Wasi>, code: i32| -> Result<()> { Err(Exit(code).into()) })?;
	l.func_wrap(m, "sched_yield", || 0)?;
	l.func_wrap(m, "clock_time_get", |mut c: Caller<Wasi>, id: i32, _prec: i64, p: i32| {
		let t = clock(id);
		put64(&mut c, p, t)?;
		Ok(0)
	})?;
	l.func_wrap(m, "clock_res_get", |mut c: Caller<Wasi>, id: i32, p: i32| {
		if !(0..4).contains(&id) {
			return Ok(EINVAL);
		}
		put64(&mut c, p, 1)?;
		Ok(0)
	})?;
	l.func_wrap(m, "poll_oneoff", |mut c: Caller<Wasi>, subs: i32, events: i32, n: i32, res: i32| poll(&mut c, subs, events, n, res, false))?;
	l.func_wrap(m, "random_get", |mut c: Caller<Wasi>, p: i32, n: i32| {
		let (b, _) = slice(&mut c, p, n)?;
		if File::open("/dev/urandom").and_then(|mut f| f.read_exact(b)).is_err() {
			// no urandom: a counter mixed up is enough for hash seeds
			let mut x = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(1, |d| d.as_nanos() as u64) | 1;
			for v in b {
				x ^= x << 13;
				x ^= x >> 7;
				x ^= x << 17;
				*v = x as u8;
			}
		}
		Ok(0)
	})?;
	l.func_wrap(m, "fd_write", |mut c: Caller<Wasi>, fd: i32, iv: i32, n: i32, res: i32| {
		gather(&mut c, iv, n, res, |w, b, _| w.fds.get(fd as usize)?.as_ref()?.write(b))
	})?;
	l.func_wrap(m, "fd_read", |mut c: Caller<Wasi>, fd: i32, iv: i32, n: i32, res: i32| {
		scatter(&mut c, iv, n, res, |w, b, _| w.fds.get(fd as usize)?.as_ref()?.read(b))
	})?;
	l.func_wrap(m, "fd_seek", |mut c: Caller<Wasi>, fd: i32, off: i64, whence: i32, res: i32| {
		let to = match whence {
			0 => SeekFrom::Start(off as u64),
			1 => SeekFrom::Current(off),
			2 => SeekFrom::End(off),
			_ => return Ok(EINVAL),
		};
		let r = match c.data_mut().fds.get_mut(fd as usize) {
			Some(Some(Fd::File(f))) => f.lock().unwrap().seek(to),
			Some(Some(_)) => return Ok(70), // ESPIPE
			_ => return Ok(EBADF),
		};
		match r {
			Ok(p) => {
				put64(&mut c, res, p)?;
				Ok(0)
			}
			Err(e) => Ok(errno(&e)),
		}
	})?;
	l.func_wrap(m, "fd_tell", |mut c: Caller<Wasi>, fd: i32, res: i32| {
		let f = match file(c.data(), fd) {
			Ok(f) => f,
			Err(e) => return Ok(e),
		};
		let r = f.lock().unwrap().stream_position();
		match r {
			Ok(p) => {
				put64(&mut c, res, p)?;
				Ok(0)
			}
			Err(e) => Ok(errno(&e)),
		}
	})?;
	// these two leave the file's position be
	l.func_wrap(m, "fd_pread", |mut c: Caller<Wasi>, fd: i32, iv: i32, n: i32, off: i64, res: i32| {
		let f = match file(c.data(), fd) {
			Ok(f) => f,
			Err(e) => return Ok(e),
		};
		scatter(&mut c, iv, n, res, |_, b, done| Some(f.lock().unwrap().read_at(b, (off as u64).wrapping_add(done as u64))))
	})?;
	l.func_wrap(m, "fd_pwrite", |mut c: Caller<Wasi>, fd: i32, iv: i32, n: i32, off: i64, res: i32| {
		let f = match file(c.data(), fd) {
			Ok(f) => f,
			Err(e) => return Ok(e),
		};
		gather(&mut c, iv, n, res, |_, b, done| {
			let f = f.lock().unwrap();
			Some(crate::proc::all(b, |b, at| f.write_at(b, (off as u64).wrapping_add((done + at) as u64))))
		})
	})?;
	let sync: [(&str, fn(&File) -> std::io::Result<()>); 2] = [("fd_sync", File::sync_all), ("fd_datasync", File::sync_data)];
	for (name, f) in sync {
		l.func_wrap(m, name, move |c: Caller<Wasi>, fd: i32| match c.data().fds.get(fd as usize) {
			Some(Some(Fd::File(d))) => f(&d.lock().unwrap()).map_or_else(|e| errno(&e), |_| 0),
			Some(Some(Fd::Dir(d))) => File::open(d).and_then(|d| f(&d)).map_or_else(|e| errno(&e), |_| 0),
			Some(Some(Fd::Pre(d))) => File::open(pre(c.data(), d)).and_then(|d| f(&d)).map_or_else(|e| errno(&e), |_| 0),
			Some(Some(_)) => EINVAL,
			_ => EBADF,
		})?;
	}
	// moves from to the number to, closing what was there. Both must be open
	l.func_wrap(m, "fd_renumber", |mut c: Caller<Wasi>, from: i32, to: i32| {
		let w = c.data_mut();
		let fds = &mut w.fds;
		let (from, to) = (from as usize, to as usize);
		if !matches!((fds.get(from), fds.get(to)), (Some(Some(_)), Some(Some(_)))) {
			return EBADF;
		}
		if from != to {
			fds[to] = fds[from].take();
			w.given.remove(&to);
			if w.given.remove(&from) {
				w.given.insert(to);
			}
			show(w, from);
			show(w, to);
		}
		0
	})?;
	l.func_wrap(m, "fd_close", |mut c: Caller<Wasi>, fd: i32| {
		let w = c.data_mut();
		match w.fds.get_mut(fd as usize) {
			Some(f @ Some(_)) => {
				*f = None;
				w.given.remove(&(fd as usize));
				show(w, fd as usize);
				0
			}
			_ => EBADF,
		}
	})?;
	l.func_wrap(m, "fd_fdstat_get", |mut c: Caller<Wasi>, fd: i32, p: i32| {
		let ft = match c.data().fds.get(fd as usize) {
			// a char device means a terminal, so programs know to line buffer, or prompt
			Some(Some(Fd::Std(n))) => if crate::proc::std_tty(*n) { FT_CHAR } else { 0 },
			Some(Some(Fd::Pre(_) | Fd::Dir(_))) => FT_DIR,
			Some(Some(Fd::File(f))) => {
				let f = f.lock().unwrap();
				match f.metadata().map_or(FT_FILE, |m| filetype(&m)) {
					FT_CHAR if !f.is_terminal() => 0,
					t => t,
				}
			}
			Some(Some(Fd::PipeR(_) | Fd::PipeW(_))) => 0,
			_ => return Ok(EBADF),
		};
		let mut b = [0u8; 24];
		b[0] = ft;
		// all rights
		b[8..24].fill(0xff);
		put(&mut c, p, &b)?;
		Ok(0)
	})?;
	l.func_wrap(m, "fd_fdstat_set_flags", |_: Caller<Wasi>, _: i32, _: i32| 0)?;
	l.func_wrap(m, "fd_filestat_get", |mut c: Caller<Wasi>, fd: i32, p: i32| {
		let r = match c.data().fds.get(fd as usize) {
			Some(Some(Fd::File(f))) => f.lock().unwrap().metadata(),
			Some(Some(Fd::Dir(d))) => std::fs::metadata(d),
			Some(Some(Fd::Pre(d))) => std::fs::metadata(pre(c.data(), d)),
			Some(Some(_)) => {
				let mut b = [0u8; 64];
				b[16] = FT_CHAR;
				put(&mut c, p, &b)?;
				return Ok(0);
			}
			_ => return Ok(EBADF),
		};
		match r {
			Ok(m) => filestat(&mut c, p, &m),
			Err(e) => Ok(errno(&e)),
		}
	})?;
	l.func_wrap(m, "path_filestat_get", |mut c: Caller<Wasi>, dir: i32, flags: i32, p: i32, n: i32, res: i32| {
		let path = match path(&mut c, dir, p, n)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		// flag 1 follows symlinks
		let r = if flags & 1 != 0 { std::fs::metadata(path) } else { std::fs::symlink_metadata(path) };
		match r {
			Ok(m) => filestat(&mut c, res, &m),
			Err(e) => Ok(errno(&e)),
		}
	})?;
	l.func_wrap(m, "fd_prestat_get", |mut c: Caller<Wasi>, fd: i32, p: i32| {
		// other fds have type 1, which libcs skip: they look from 3 up to the first that isn't open
		let (ty, n) = match c.data().fds.get(fd as usize) {
			Some(Some(Fd::Pre(name))) => (0, name.len() as u32),
			Some(Some(_)) => (1, 0),
			_ => return Ok(EBADF),
		};
		put32(&mut c, p, ty)?;
		put32(&mut c, p + 4, n)?;
		Ok(0)
	})?;
	l.func_wrap(m, "fd_prestat_dir_name", |mut c: Caller<Wasi>, fd: i32, p: i32, n: i32| {
		let Some(Some(Fd::Pre(name))) = c.data().fds.get(fd as usize) else { return Ok(EBADF) };
		let b = &name.as_bytes()[..name.len().min(n as usize)];
		put(&mut c, p, b)?;
		Ok(0)
	})?;
	l.func_wrap(
		m,
		"path_open",
		|mut c: Caller<Wasi>, dir: i32, _df: i32, p: i32, n: i32, of: i32, rights: i64, _ri: i64, ff: i32, res: i32| {
			let path = match path(&mut c, dir, p, n)? {
				Ok(p) => p,
				Err(e) => return Ok(e),
			};
			// oflags: 1 create, 2 directory, 4 excl, 8 trunc. fdflags 1 append. rights 2 read, 64 write
			let fd = if of & 2 != 0 || (of & 1 == 0 && path.is_dir()) {
				match std::fs::read_dir(&path) {
					Ok(_) => Fd::Dir(path),
					Err(e) => return Ok(errno(&e)),
				}
			} else {
				let w = rights & 64 != 0 || of & 9 != 0 || ff & 1 != 0;
				use std::os::unix::fs::FileTypeExt;
				// opening a fifo waits for its other end, & std would go on waiting after a signal
				if std::fs::metadata(&path).is_ok_and(|m| m.file_type().is_fifo()) && of & 5 != 5 {
					let how = if !w { libc::O_RDONLY } else if rights & 2 != 0 { libc::O_RDWR } else { libc::O_WRONLY };
					let name = cpath(&path);
					let f = loop {
						let r = {
							let _s = crate::proc::Asleep::new();
							// SAFETY: name ends in a 0, & a fd it gives is ours
							match unsafe { libc::open(name.as_ptr(), how | libc::O_CLOEXEC) } {
								-1 => Err(std::io::Error::last_os_error()),
								fd => Ok(unsafe { <File as std::os::fd::FromRawFd>::from_raw_fd(fd) }),
							}
						};
						match r {
							Ok(f) => break f,
							Err(e) if eintr(&e) => {
								if signals(&mut c)? {
									return Ok(EINTR);
								}
							}
							Err(e) => return Ok(errno(&e)),
						}
					};
					let i = add_fd(c.data_mut(), Fd::File(Open::new(f)));
					put32(&mut c, res, i as u32)?;
					return Ok(0);
				}
				let r = OpenOptions::new()
					.read(rights & 2 != 0 || !w)
					.write(w && ff & 1 == 0)
					.append(ff & 1 != 0)
					.create(of & 1 != 0 && of & 4 == 0)
					.create_new(of & 5 == 5)
					.truncate(of & 8 != 0)
					.mode(0o666 & !c.data().umask)
					.open(&path);
				match r {
					Ok(f) => Fd::File(Open::new(f)),
					Err(e) => return Ok(errno(&e)),
				}
			};
			let i = add_fd(c.data_mut(), fd);
			put32(&mut c, res, i as u32)?;
			Ok(0)
		},
	)?;
	l.func_wrap(m, "fd_readdir", |mut c: Caller<Wasi>, fd: i32, buf: i32, len: i32, cookie: i64, res: i32| {
		let dir = match c.data().fds.get(fd as usize) {
			Some(Some(Fd::Dir(d))) => d.clone(),
			Some(Some(Fd::Pre(d))) => pre(c.data(), d),
			Some(Some(_)) => return Ok(ENOTDIR),
			_ => return Ok(EBADF),
		};
		let mut names: Vec<(OsString, u8, u64)> = match std::fs::read_dir(&dir) {
			Ok(rd) => rd
				.flatten()
				.map(|e| {
					use std::os::unix::fs::DirEntryExt;
					let ft = e.file_type().map_or(0, ftype);
					(e.file_name(), ft, e.ino())
				})
				.collect(),
			Err(e) => return Ok(errno(&e)),
		};
		// sorted, so cookies stay put between calls
		names.sort();
		// each entry: next cookie u64, inode u64, name length u32, type u8, 3 pad, the name
		let mut out = Vec::new();
		for (i, (name, ft, ino)) in names.iter().enumerate().skip(cookie as usize) {
			out.extend((i as u64 + 1).to_le_bytes());
			out.extend(ino.to_le_bytes());
			out.extend((name.len() as u32).to_le_bytes());
			out.extend([*ft, 0, 0, 0]);
			out.extend(name.as_bytes());
			if out.len() >= len as usize {
				break;
			}
		}
		// a full buffer tells the caller there may be more
		out.truncate(len as usize);
		put(&mut c, buf, &out)?;
		put32(&mut c, res, out.len() as u32)?;
		Ok(0)
	})?;
	// each gets the path & the umask
	let simple: [(&str, fn(PathBuf, u32) -> std::io::Result<()>); 3] = [
		("path_create_directory", |p, um| std::fs::DirBuilder::new().mode(0o777 & !um).create(p)),
		("path_unlink_file", |p, _| std::fs::remove_file(p)),
		("path_remove_directory", |p, _| std::fs::remove_dir(p)),
	];
	for (name, f) in simple {
		l.func_wrap(m, name, move |mut c: Caller<Wasi>, dir: i32, p: i32, n: i32| {
			match path(&mut c, dir, p, n)? {
				Ok(p) => Ok(f(p, c.data().umask).map_or_else(|e| errno(&e), |_| 0)),
				Err(e) => Ok(e),
			}
		})?;
	}
	l.func_wrap(m, "path_rename", |mut c: Caller<Wasi>, d1: i32, p1: i32, n1: i32, d2: i32, p2: i32, n2: i32| {
		let a = match path(&mut c, d1, p1, n1)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		let b = match path(&mut c, d2, p2, n2)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		Ok(std::fs::rename(a, b).map_or_else(|e| errno(&e), |_| 0))
	})?;
	l.func_wrap(m, "path_link", |mut c: Caller<Wasi>, d1: i32, flags: i32, p1: i32, n1: i32, d2: i32, p2: i32, n2: i32| {
		let a = match path(&mut c, d1, p1, n1)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		let b = match path(&mut c, d2, p2, n2)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		// flag 1 follows a symlink at a, else the link itself gets the new name
		let a = if flags & 1 != 0 { std::fs::canonicalize(&a).unwrap_or(a) } else { a };
		Ok(std::fs::hard_link(a, b).map_or_else(|e| errno(&e), |_| 0))
	})?;
	l.func_wrap(m, "path_symlink", |mut c: Caller<Wasi>, p1: i32, n1: i32, d: i32, p2: i32, n2: i32| {
		let target = OsString::from_vec(bytes(&mut c, p1, n1)?);
		let b = match path(&mut c, d, p2, n2)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		Ok(std::os::unix::fs::symlink(target, b).map_or_else(|e| errno(&e), |_| 0))
	})?;
	l.func_wrap(m, "path_readlink", |mut c: Caller<Wasi>, d: i32, p: i32, n: i32, buf: i32, len: i32, res: i32| {
		let a = match path(&mut c, d, p, n)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		match std::fs::read_link(a) {
			Ok(t) => {
				let t = t.as_os_str().as_bytes();
				let k = t.len().min(len as u32 as usize);
				put(&mut c, buf, &t[..k])?;
				put32(&mut c, res, k as u32)?;
				Ok(0)
			}
			Err(e) => Ok(errno(&e)),
		}
	})?;
	l.func_wrap(m, "path_filestat_set_times", |mut c: Caller<Wasi>, d: i32, flags: i32, p: i32, n: i32, at: i64, mt: i64, fst: i32| {
		let a = match path(&mut c, d, p, n)? {
			Ok(p) => p,
			Err(e) => return Ok(e),
		};
		Ok(set_times(None, Some(&a), flags & 1 != 0, at, mt, fst))
	})?;
	l.func_wrap(m, "fd_filestat_set_times", |c: Caller<Wasi>, fd: i32, at: i64, mt: i64, fst: i32| {
		Ok(match c.data().fds.get(fd as usize) {
			Some(Some(Fd::File(f))) => set_times(Some(&f.lock().unwrap()), None, true, at, mt, fst),
			Some(Some(Fd::Dir(d))) => set_times(None, Some(d), true, at, mt, fst),
			Some(Some(_)) => EINVAL,
			_ => EBADF,
		})
	})?;
	l.func_wrap(m, "fd_filestat_set_size", |c: Caller<Wasi>, fd: i32, size: i64| {
		Ok(match c.data().fds.get(fd as usize) {
			Some(Some(Fd::File(f))) => f.lock().unwrap().set_len(size as u64).map_or_else(|e| errno(&e), |_| 0),
			Some(Some(_)) => EINVAL,
			_ => EBADF,
		})
	})?;
	waxos(&mut l)?;
	waxos_fs(&mut l)?;
	math(&mut l)?;
	Ok(l)
}

// Tells other commands what fd i is now, after it changed
fn show(w: &Wasi, i: usize) {
	let mut seen = w.entry.0.seen.lock().unwrap();
	match w.fds.get(i).and_then(|f| f.as_ref()).and_then(Seen::of) {
		Some(s) => seen.insert(i, s),
		None => seen.remove(&i),
	};
}

// Puts fd in the lowest free slot, giving its number
fn add_fd(w: &mut Wasi, fd: Fd) -> i32 {
	let i = w.fds.iter().position(Option::is_none).unwrap_or(w.fds.len());
	if i == w.fds.len() {
		w.fds.push(None);
	}
	w.fds[i] = Some(fd);
	show(w, i);
	i as i32
}

// Words each ending in a 0, as spawn takes them
fn words(b: &[u8]) -> Vec<OsString> {
	let mut w: Vec<OsString> = b.split(|&x| x == 0).map(|w| OsStr::from_bytes(w).to_os_string()).collect();
	if b.last() == Some(&0) || b.is_empty() {
		w.pop();
	}
	w
}

// The fds of a command we start: those we were given, then changed by list, pairs of its fd & ours.
// Gives None when one of them is bad
fn kid_fds(w: &Wasi, list: &[i32]) -> Option<Vec<Option<Fd>>> {
	let mut kid: Vec<Option<Fd>> = Vec::new();
	let mut give = |i: usize, f: Option<Fd>| {
		kid.resize(kid.len().max(i + 1), None);
		kid[i] = f;
	};
	for &i in &w.given {
		give(i, w.fds[i].clone());
	}
	for p in list.chunks(2) {
		if !(0..MAXFD).contains(&p[0]) {
			return None;
		}
		let f = match p[1] {
			-1 => None,
			n => Some(match w.fds.get(n as usize)?.as_ref()? {
				// it gets preopened dirs of its own
				Fd::Pre(d) => Fd::Dir(pre(w, d)),
				f => f.clone(),
			}),
		};
		give(p[0] as usize, f);
	}
	// 0 to 2 are never free, or the next file opened would be taken for stdout.
	// Closed ones read as end of file, & can't be written to
	for i in 0..3 {
		if kid.get(i).is_none_or(|f| f.is_none()) {
			let (r, w) = crate::proc::pipe();
			kid.resize(kid.len().max(i + 1), None);
			kid[i] = Some(if i == 0 { Fd::PipeR(r) } else { Fd::PipeW(w) });
		}
	}
	Some(kid)
}

// What a program starts with: its args, environment & fds
type Start = (Vec<OsString>, Vec<OsString>, Vec<Option<Fd>>);

// Reads the args spawn & exec share. The inner error is an errno
fn prepare(c: &mut Caller<Wasi>, argv: i32, len: i32, env: i32, envlen: i32, fds: i32, n: i32) -> Result<std::result::Result<Start, i32>> {
	if !(0..=MAXFD).contains(&n) {
		return Ok(Err(EINVAL));
	}
	let mut argv = words(&bytes(c, argv, len)?);
	let env = if envlen == -1 { c.data().env.clone() } else { words(&bytes(c, env, envlen)?) };
	let fds: Vec<i32> = bytes(c, fds, n * 8)?.chunks(4).map(|b| i32::from_le_bytes(b.try_into().unwrap())).collect();
	let w = c.data();
	let Some(fds) = kid_fds(w, &fds) else { return Ok(Err(EBADF)) };
	if argv.is_empty() || find(&argv[0], &w.cwd).is_none() {
		return Ok(Err(ENOENT));
	}
	// a relative path is from our current dir, not waxhost's
	if argv[0].as_bytes().contains(&b'/') {
		argv[0] = w.cwd.join(&argv[0]).into_os_string();
	}
	Ok(Ok((argv, env, fds)))
}

// The waxos module: what a shell needs that WASI lacks. Each gives 0 or a WASI errno
fn waxos(l: &mut Linker<Wasi>) -> Result<()> {
	let m = "waxos";
	// spawn(argv, len, env, envlen, fds, n, res): runs a command on a thread of its own. argv is len bytes
	// of words, each ending in a 0, & env the same for its environment, or ours with envlen -1.
	// It gets our current dir & the fds we were given. fds has n pairs of i32s to change those: its fd,
	// then ours, or -1 to close it. Puts its pid at res. ENOENT when there's no such command
	l.func_wrap(m, "spawn", |mut c: Caller<Wasi>, argv: i32, len: i32, env: i32, envlen: i32, fds: i32, n: i32, res: i32| {
		let (argv, env, fds) = match prepare(&mut c, argv, len, env, envlen, fds, n)? {
			Ok(s) => s,
			Err(e) => return Ok(e),
		};
		let w = c.data_mut();
		let me = &w.entry.0;
		let entry = crate::proc::Entry::new(Some(me), me.kids.load(std::sync::atomic::Ordering::Relaxed));
		let pid = entry.0.pid;
		let tx = w.kids.tx.clone();
		let cx = Ctx { env, cwd: w.cwd.clone(), entry, umask: w.umask, fds, kids: Kids::new() };
		if crate::proc::spawn(argv, cx, move |code, t| {
			let _ = tx.send((pid, code, t));
			crate::proc::changed();
		}).is_err() {
			return Ok(EAGAIN);
		}
		w.kids.live.insert(pid);
		put32(&mut c, res, pid as u32)?;
		Ok(0)
	})?;
	// exec(argv, len, env, envlen, fds, n): runs a command in our place, with args as spawn has them. It keeps
	// our pid, current dir, umask & the commands we started. Returns only on an error
	l.func_wrap(m, "exec", |mut c: Caller<Wasi>, argv: i32, len: i32, env: i32, envlen: i32, fds: i32, n: i32| {
		match prepare(&mut c, argv, len, env, envlen, fds, n)? {
			Ok(s) => {
				c.data_mut().next = Some(s);
				Err(Exit(0).into())
			}
			Err(e) => Ok(e),
		}
	})?;
	// wait(pid, how, res): waits for that command to end, or any with pid -1.
	// Puts its pid at res & its status at res+4. how is bits: with 1 it doesn't wait, & when none has ended the
	// pid is 0. With 2 one that was stopped counts too, & its status is 256 + the signal's number.
	// ECHILD when there's none to wait for, EINTR when a signal we catch came first
	l.func_wrap(m, "wait", |mut c: Caller<Wasi>, pid: i32, how: i32, res: i32| {
		loop {
			let watch = crate::proc::Watch::new();
			let w = &mut c.data_mut().kids;
			w.reap();
			let hit = if pid < 0 { w.done.keys().next().copied() } else { w.done.contains_key(&pid).then_some(pid) };
			if let Some(p) = hit {
				let (st, t) = w.done.remove(&p).unwrap();
				crate::proc::add_kids(t);
				w.live.remove(&p);
				put32(&mut c, res, p as u32)?;
				put32(&mut c, res + 4, st as u32)?;
				return Ok(0);
			}
			if if pid < 0 { w.live.is_empty() } else { !w.live.contains(&pid) } {
				return Ok(ECHILD);
			}
			if how & 2 != 0 && let Some((p, sig)) = crate::proc::stopped(&w.live, pid) {
				put32(&mut c, res, p as u32)?;
				put32(&mut c, res + 4, 256 + sig as u32)?;
				return Ok(0);
			}
			if how & 1 != 0 {
				put32(&mut c, res, 0)?;
				return Ok(0);
			}
			if c.data().entry.0.interrupted() {
				if signals(&mut c)? {
					return Ok(EINTR);
				}
				continue;
			}
			watch.wait(None);
		}
	})?;
	// poll(subs, events, n, res): poll_oneoff, which can also wait for commands to end
	l.func_wrap(m, "poll", |mut c: Caller<Wasi>, subs: i32, events: i32, n: i32, res: i32| poll(&mut c, subs, events, n, res, true))?;
	// times(res): puts 4 u64s at res, CPU times in ns: ours in user code, ours in the system,
	// & the same two for the commands we waited for, with those they waited for
	l.func_wrap(m, "times", |mut c: Caller<Wasi>, res: i32| {
		let (t, k) = crate::proc::times();
		for (i, v) in t.into_iter().chain(k).enumerate() {
			put64(&mut c, res + i as i32 * 8, v)?;
		}
		Ok(0)
	})?;
	// pipe(res): puts a pipe's read fd at res & its write fd at res+4
	l.func_wrap(m, "pipe", |mut c: Caller<Wasi>, res: i32| {
		let (r, w) = crate::proc::pipe();
		let r = add_fd(c.data_mut(), Fd::PipeR(r));
		let w = add_fd(c.data_mut(), Fd::PipeW(w));
		put32(&mut c, res, r as u32)?;
		put32(&mut c, res + 4, w as u32)?;
		Ok(0)
	})?;
	// textfd(ptr, len, res): puts at res an fd to read those bytes from, for a here-doc
	l.func_wrap(m, "textfd", |mut c: Caller<Wasi>, p: i32, n: i32, res: i32| {
		let b = bytes(&mut c, p, n)?;
		let fd = add_fd(c.data_mut(), Fd::PipeR(crate::proc::filled(&b)));
		put32(&mut c, res, fd as u32)?;
		Ok(0)
	})?;
	// chdir(path, len): changes this program's current dir. A relative path is from the one now
	l.func_wrap(m, "chdir", |mut c: Caller<Wasi>, p: i32, n: i32| {
		let b = bytes(&mut c, p, n)?;
		let d = absolute(&c.data().cwd, OsStr::from_bytes(&b));
		Ok(match std::fs::metadata(&d) {
			Ok(md) if md.is_dir() => {
				*c.data().entry.0.cwd.lock().unwrap() = d.clone();
				c.data_mut().cwd = d;
				0
			}
			Ok(_) => ENOTDIR,
			Err(e) => errno(&e),
		})
	})?;
	// getcwd(buf, len, res): puts the current dir at buf & its length at res. ERANGE when it's longer than len
	l.func_wrap(m, "getcwd", |mut c: Caller<Wasi>, p: i32, n: i32, res: i32| {
		let d = c.data().cwd.as_os_str().as_bytes().to_vec();
		if d.len() > n as usize {
			return Ok(68);
		}
		put(&mut c, p, &d)?;
		put32(&mut c, res, d.len() as u32)?;
		Ok(0)
	})?;
	// getpid(): this program's pid
	l.func_wrap(m, "getpid", |c: Caller<Wasi>| c.data().entry.0.pid)?;
	// getppid(): that of the program that started it, 1 once that has ended, or 0 for the first
	l.func_wrap(m, "getppid", |c: Caller<Wasi>| c.data().entry.0.ppid.load(std::sync::atomic::Ordering::Relaxed))?;
	// kill(pid, sig): sends a signal, by Linux's numbers. 0 only looks whether pid is there. pid 0 is this program & all
	// it started, & those started, -1 all but this one & the first, & less than that -pid, its process group & all it
	// started. ESRCH when there's none
	l.func_wrap(m, "kill", |mut c: Caller<Wasi>, pid: i32, sig: i32| {
		if !(0..crate::proc::NSIG).contains(&sig) {
			return Ok(EINVAL);
		}
		let found = crate::proc::kill(&c.data().entry.0, pid, sig);
		// one of them may be us
		signals(&mut c)?;
		Ok(if found { 0 } else { ESRCH })
	})?;
	// group(how): the process group of the programs we start from now on: 0 is ours, -1 a new one for each, with its pid
	// as its number, -2 the same & it's put in front, & more than 0 is that one. Gives our own group
	l.func_wrap(m, "group", |c: Caller<Wasi>, how: i32| {
		let p = &c.data().entry.0;
		p.kids.store(how.max(crate::proc::NEW_FRONT), std::sync::atomic::Ordering::Relaxed);
		p.group
	})?;
	// front(group): the group that ^C, ^\ & ^Z signal, & that may read the terminal. With 0, as at the start, the first
	// two go to all programs, & ^Z does nothing
	l.func_wrap(m, "front", |_: Caller<Wasi>, g: i32| crate::proc::set_front(g.max(0)))?;
	// ttyget(fd, res): the terminal's modes, as i32s at res: 1 when it gives whole lines, 1 when it echoes, 1 when ^C, ^\ &
	// ^Z signal, then its rows & columns, 0 when it can't tell. ENOTTY when fd isn't a terminal
	l.func_wrap(m, "ttyget", |mut c: Caller<Wasi>, fd: i32, res: i32| {
		crate::proc::flush();
		let Some(n) = tty(c.data(), fd) else { return Ok(ENOTTY) };
		// SAFETY: both only write what they're given
		let (e, t, w) = unsafe {
			let mut t: libc::termios = std::mem::zeroed();
			let mut w: libc::winsize = std::mem::zeroed();
			let e = libc::tcgetattr(n, &mut t);
			libc::ioctl(n, libc::TIOCGWINSZ, &mut w);
			(e, t, w)
		};
		if e != 0 {
			return Ok(ENOTTY);
		}
		let on = |b| (t.c_lflag & b != 0) as u32;
		for (i, v) in [on(libc::ICANON), on(libc::ECHO), on(libc::ISIG), w.ws_row as u32, w.ws_col as u32].into_iter().enumerate() {
			put32(&mut c, res + 4 * i as i32, v)?;
		}
		Ok(0)
	})?;
	// ttyset(fd, lines, echo, signals): sets the first three of those. Without lines each key can be read as it's typed
	l.func_wrap(m, "ttyset", |c: Caller<Wasi>, fd: i32, lines: i32, echo: i32, sigs: i32| {
		crate::proc::flush();
		let Some(n) = tty(c.data(), fd) else { return ENOTTY };
		// SAFETY: t is written before it's read
		unsafe {
			let mut t: libc::termios = std::mem::zeroed();
			if libc::tcgetattr(n, &mut t) != 0 {
				return ENOTTY;
			}
			let mut set = |b: libc::tcflag_t, on: bool| if on { t.c_lflag |= b } else { t.c_lflag &= !b };
			// IEXTEN has ^V, & IXON ^S & ^Q
			set(libc::ICANON | libc::IEXTEN, lines != 0);
			set(libc::ECHO, echo != 0);
			set(libc::ISIG, sigs != 0);
			if lines != 0 { t.c_iflag |= libc::IXON } else { t.c_iflag &= !libc::IXON }
			if lines == 0 {
				t.c_cc[libc::VMIN] = 1;
				t.c_cc[libc::VTIME] = 0;
			}
			libc_errno(libc::tcsetattr(n, libc::TCSADRAIN, &t))
		}
	})?;
	// signal(sig, how): what a signal does from now on: 0 the default, 1 nothing, 2 it's kept for sigtake, & ends a call
	// that waits with EINTR. Gives what it did before, or -1 for a bad one. Programs we start or
	// exec ignore what we do, & have the default for the rest
	l.func_wrap(m, "signal", |mut c: Caller<Wasi>, sig: i32, how: i32| {
		if !(1..crate::proc::NSIG).contains(&sig) || !(0..3).contains(&how) {
			return Ok(-1);
		}
		let old = c.data().entry.0.set(sig, how);
		signals(&mut c)?;
		Ok(old)
	})?;
	// sigtake(): the next signal that came & is caught, or 0
	l.func_wrap(m, "sigtake", |c: Caller<Wasi>| c.data().entry.0.take())?;
	// title(ptr, len): what proc gives as our args from now on, words each ending in a 0
	l.func_wrap(m, "title", |mut c: Caller<Wasi>, p: i32, n: i32| -> Result<()> {
		let w = words(&bytes(&mut c, p, n)?);
		*c.data().entry.0.args.lock().unwrap() = w;
		Ok(())
	})?;
	// proc(pid, buf, len, res): the running program with this pid, or the next higher one there is, else ESRCH.
	// At buf: pid u32, parent's u32, state u32 (R runs, S waits, T is stopped), length of its args u32, start u64 in ns
	// since 1970, CPU time u64 in ns, memory in bytes u64, then its args, each ending in a 0. Puts at res how long
	// that is; what's past len is left out
	l.func_wrap(m, "proc", |mut c: Caller<Wasi>, pid: i32, buf: i32, len: i32, res: i32| {
		let Some(p) = crate::proc::after(pid) else { return Ok(ESRCH) };
		let (state, cpu) = p.state();
		let mut args = Vec::new();
		for a in p.args.lock().unwrap().iter() {
			args.extend(a.as_bytes());
			args.push(0);
		}
		let ppid = p.ppid.load(std::sync::atomic::Ordering::Relaxed);
		let mut b = Vec::new();
		for v in [p.pid as u32, ppid as u32, state as u32, args.len() as u32] {
			b.extend(v.to_le_bytes());
		}
		for v in [p.start, cpu, p.size.load(std::sync::atomic::Ordering::Relaxed) as u64] {
			b.extend(v.to_le_bytes());
		}
		b.extend(args);
		put(&mut c, buf, &b[..b.len().min(len as u32 as usize)])?;
		put32(&mut c, res, b.len() as u32)?;
		Ok(0)
	})?;
	// files(pid, buf, len, res): what the running program with this pid uses, or ESRCH. At buf, 24 bytes for each:
	// dev u64, ino u64, how u32 (c its current dir, r its root dir, f an open fd) & the fd u32. Puts at res how long that is;
	// what's past len is left out
	l.func_wrap(m, "files", |mut c: Caller<Wasi>, pid: i32, buf: i32, len: i32, res: i32| {
		use std::os::unix::fs::MetadataExt;
		let Some(p) = crate::proc::after(pid).filter(|p| p.pid == pid) else { return Ok(ESRCH) };
		let mut b = Vec::new();
		let mut add = |m: std::fs::Metadata, how: u8, fd: usize| {
			b.extend(m.dev().to_le_bytes());
			b.extend(m.ino().to_le_bytes());
			b.extend((how as u32).to_le_bytes());
			b.extend((fd as u32).to_le_bytes());
		};
		let cwd = p.cwd.lock().unwrap().clone();
		for (d, how) in [(cwd.as_path(), b'c'), (std::path::Path::new("/"), b'r')] {
			if let Ok(m) = std::fs::metadata(d) {
				add(m, how, 0);
			}
		}
		for (&i, s) in p.seen.lock().unwrap().iter() {
			if let Some(m) = s.meta() {
				add(m, b'f', i);
			}
		}
		put(&mut c, buf, &b[..b.len().min(len as u32 as usize)])?;
		put32(&mut c, res, b.len() as u32)?;
		Ok(0)
	})?;
	// module_new(ptr, len): compiles the wasm at ptr. Gives its handle, or less than 0 on an error
	l.func_wrap(m, "module_new", |mut c: Caller<Wasi>, p: i32, n: i32| {
		let b = bytes(&mut c, p, n)?;
		let o = compile(c.engine(), &b).map_or_else(|e| Obj::Err(format!("{e:?}")), Obj::Mod);
		Ok(add_obj(c.data_mut(), o))
	})?;
	// module_error(h, ptr, len): why module_new or instantiate failed, given what they gave.
	// Puts up to len bytes at ptr & gives the whole length
	l.func_wrap(m, "module_error", |mut c: Caller<Wasi>, h: i32, p: i32, n: i32| {
		let Some(Obj::Err(e)) = obj(c.data(), h.abs()) else { return Ok(0) };
		let e = e.clone().into_bytes();
		put(&mut c, p, &e[..e.len().min(n.max(0) as usize)])?;
		Ok(e.len() as i32)
	})?;
	// instantiate(h, rt, base, tbase): makes an instance of module h. Imports from the system's modules are the system's,
	// rt.* are instance rt's exports, & the rest are the caller's exports, by name. With rt 0, rt.* are
	// the caller's too. __memory_base & __table_base are globals with base & tbase, where an object's data
	// & table entries go. Gives its handle, or less than 0 on an error
	l.func_wrap(m, "instantiate", |mut c: Caller<Wasi>, h: i32, rt: i32, base: i32, tbase: i32| -> Result<i32> {
		let Some(Obj::Mod(module)) = obj(c.data(), h) else { return Ok(add_obj(c.data_mut(), Obj::Err("not a module".into()))) };
		let module = module.clone();
		let rt = match rt {
			0 => None,
			_ => match obj(c.data(), rt) {
				Some(Obj::Inst(i, _)) => Some(*i),
				_ => return Ok(add_obj(c.data_mut(), Obj::Err("rt is not an instance".into()))),
			},
		};
		let from = c.data().cur;
		match link(&mut c, &module, rt, from, (base, tbase)) {
			Ok(i) => {
				let mem = i.exports(&mut c).find_map(|e| e.into_memory());
				Ok(add_obj(c.data_mut(), Obj::Inst(i, mem)))
			}
			Err(e) if e.is::<Exit>() => Err(e),
			Err(e) => Ok(add_obj(c.data_mut(), Obj::Err(format!("{e:?}")))),
		}
	})?;
	// export_func(inst, ptr, len, like): the func inst exports by that name, null if none.
	// With like not null & of another type, it's a func of like's type that calls the export, so the caller can cast it
	// to a type of its own when the export's type is in a rec group the caller can't name
	l.func_wrap(m, "export_func", |mut c: Caller<Wasi>, h: i32, p: i32, n: i32, like: Option<Func>| -> Result<Option<Func>> {
		let Some(Obj::Inst(i, _)) = obj(c.data(), h) else { return Ok(None) };
		let i = *i;
		let name = String::from_utf8_lossy(&bytes(&mut c, p, n)?).into_owned();
		let Some(f) = i.get_func(&mut c, &name) else { return Ok(None) };
		Ok(Some(match like {
			None => f,
			Some(l) if f.ty(&c).matches(&l.ty(&c)) => f,
			Some(l) => {
				let ty = l.ty(&c);
				Func::new(&mut c, ty, move |mut c, a, r| f.call(&mut c, a, r))
			}
		}))
	})?;
	// mem_read(inst, from, to, len): copies len bytes at from in inst's memory to ours at to
	l.func_wrap(m, "mem_read", |mut c: Caller<Wasi>, h: i32, from: i32, to: i32, n: i32| -> Result<i32> {
		let Some(Obj::Inst(_, Some(im))) = obj(c.data(), h) else { return Ok(EBADF) };
		let im = *im;
		let m = mem(&mut c)?;
		let fits = |m: Memory, p: i32| p as u32 as usize + n as u32 as usize <= m.data_size(&c);
		if !fits(im, from) || !fits(m, to) {
			return Ok(EFAULT);
		}
		let mut b = space(n as u32 as usize)?;
		im.read(&c, from as u32 as usize, &mut b)?;
		Ok(m.write(&mut c, to as u32 as usize, &b).map_or(EFAULT, |_| 0))
	})?;
	// mem_write(inst, to, from, len): copies len bytes at from in our memory to inst's at to,
	// growing inst's memory if it's too small
	l.func_wrap(m, "mem_write", |mut c: Caller<Wasi>, h: i32, to: i32, from: i32, n: i32| -> Result<i32> {
		let Some(Obj::Inst(_, Some(im))) = obj(c.data(), h) else { return Ok(EBADF) };
		let im = *im;
		let b = bytes(&mut c, from, n)?;
		let end = to as u32 as usize + b.len();
		let have = im.data_size(&c);
		if end > have && im.grow(&mut c, (end - have).div_ceil(65536) as u64).is_err() {
			return Ok(EFAULT);
		}
		Ok(im.write(&mut c, to as u32 as usize, &b).map_or(EFAULT, |_| 0))
	})?;
	// drop(h): forgets a module, error or instance
	l.func_wrap(m, "drop", |mut c: Caller<Wasi>, h: i32| {
		if let Some(o) = c.data_mut().objs.get_mut((h as usize).wrapping_sub(1)) {
			*o = None;
		}
	})?;
	Ok(())
}

// The path text at (p, n), as a path from the current dir
fn wpath(c: &mut Caller<Wasi>, p: i32, n: i32) -> Result<PathBuf> {
	let a = OsString::from_vec(bytes(c, p, n)?);
	Ok(c.data().cwd.join(a))
}

// waxos.stat's 80 bytes: dev u64, ino u64, mode u32, nlink u32, uid u32, gid u32, size u64,
// atime mtime ctime u64 ns, blocks of 512 bytes u64, rdev u64 (a device's own number)
fn putstat(c: &mut Caller<Wasi>, res: i32, m: &std::fs::Metadata) -> Result<i32> {
	use std::os::unix::fs::MetadataExt;
	let mut b = [0u8; 80];
	b[0..8].copy_from_slice(&m.dev().to_le_bytes());
	b[8..16].copy_from_slice(&m.ino().to_le_bytes());
	b[16..20].copy_from_slice(&m.mode().to_le_bytes());
	b[20..24].copy_from_slice(&(m.nlink() as u32).to_le_bytes());
	b[24..28].copy_from_slice(&m.uid().to_le_bytes());
	b[28..32].copy_from_slice(&m.gid().to_le_bytes());
	b[32..40].copy_from_slice(&m.size().to_le_bytes());
	let ns = |s: i64, n: i64| (s as u64).wrapping_mul(1_000_000_000).wrapping_add(n as u64).to_le_bytes();
	b[40..48].copy_from_slice(&ns(m.atime(), m.atime_nsec()));
	b[48..56].copy_from_slice(&ns(m.mtime(), m.mtime_nsec()));
	b[56..64].copy_from_slice(&ns(m.ctime(), m.ctime_nsec()));
	b[64..72].copy_from_slice(&m.blocks().to_le_bytes());
	b[72..80].copy_from_slice(&m.rdev().to_le_bytes());
	put(c, res, &b)?;
	Ok(0)
}

// More of the waxos module: the file metadata POSIX has & WASI lacks. Paths are from the current dir.
// Each gives 0 or a WASI errno
fn waxos_fs(l: &mut Linker<Wasi>) -> Result<()> {
	let m = "waxos";
	// stat(path, len, follow, res): path's metadata at res, as putstat. With follow 0 a symlink is itself
	l.func_wrap(m, "stat", |mut c: Caller<Wasi>, p: i32, n: i32, follow: i32, res: i32| {
		let a = wpath(&mut c, p, n)?;
		match if follow != 0 { std::fs::metadata(a) } else { std::fs::symlink_metadata(a) } {
			Ok(md) => putstat(&mut c, res, &md),
			Err(e) => Ok(errno(&e)),
		}
	})?;
	// fstat(fd, res): the same for an open file. A pipe has only its mode & a link
	l.func_wrap(m, "fstat", |mut c: Caller<Wasi>, fd: i32, res: i32| {
		let r = match c.data().fds.get(fd as usize) {
			Some(Some(Fd::File(f))) => f.lock().unwrap().metadata(),
			Some(Some(Fd::Dir(d))) => std::fs::metadata(d),
			Some(Some(Fd::Pre(d))) => std::fs::metadata(pre(c.data(), d)),
			Some(Some(Fd::Std(n))) => crate::proc::std_meta(*n),
			Some(Some(Fd::PipeR(_) | Fd::PipeW(_))) => {
				let mut b = [0u8; 80];
				b[16..20].copy_from_slice(&(libc::S_IFIFO | 0o600).to_le_bytes());
				b[20] = 1;
				put(&mut c, res, &b)?;
				return Ok(0);
			}
			_ => return Ok(EBADF),
		};
		match r {
			Ok(md) => putstat(&mut c, res, &md),
			Err(e) => Ok(errno(&e)),
		}
	})?;
	// chmod(path, len, mode): sets the permission bits, following symlinks
	l.func_wrap(m, "chmod", |mut c: Caller<Wasi>, p: i32, n: i32, mode: i32| {
		use std::os::unix::fs::PermissionsExt;
		let a = wpath(&mut c, p, n)?;
		Ok(std::fs::set_permissions(a, std::fs::Permissions::from_mode(mode as u32 & 0o7777)).map_or_else(|e| errno(&e), |_| 0))
	})?;
	// chown(path, len, uid, gid, follow): -1 leaves uid or gid be. With follow 0 a symlink is changed itself
	l.func_wrap(m, "chown", |mut c: Caller<Wasi>, p: i32, n: i32, uid: i32, gid: i32, follow: i32| {
		let a = wpath(&mut c, p, n)?;
		let (u, g) = ((uid >= 0).then_some(uid as u32), (gid >= 0).then_some(gid as u32));
		let r = if follow != 0 { std::os::unix::fs::chown(a, u, g) } else { std::os::unix::fs::lchown(a, u, g) };
		Ok(r.map_or_else(|e| errno(&e), |_| 0))
	})?;
	// umask(mask): sets the bits new files leave out, giving the old ones. Each command has its own,
	// which starts as that of the command that ran it
	l.func_wrap(m, "umask", |mut c: Caller<Wasi>, mask: i32| std::mem::replace(&mut c.data_mut().umask, mask as u32 & 0o777) as i32)?;
	// mkfifo(path, len, mode): makes a fifo, its mode less the umask
	l.func_wrap(m, "mkfifo", |mut c: Caller<Wasi>, p: i32, n: i32, mode: i32| {
		let a = cpath(&wpath(&mut c, p, n)?);
		let mode = mode as u32 & !c.data().umask;
		Ok(libc_errno(unsafe { libc::mkfifo(a.as_ptr(), mode as libc::mode_t) }))
	})?;
	// mknod(path, len, mode, rdev): makes a device file. mode has its kind, S_IFCHR or S_IFBLK, & is less the umask
	l.func_wrap(m, "mknod", |mut c: Caller<Wasi>, p: i32, n: i32, mode: i32, rdev: i64| {
		let a = cpath(&wpath(&mut c, p, n)?);
		let mode = mode as u32 & !c.data().umask;
		Ok(libc_errno(unsafe { libc::mknod(a.as_ptr(), mode as libc::mode_t, rdev as libc::dev_t) }))
	})?;
	// statvfs(path, len, res): the file system path is on, at res as u64s: block size, blocks, free
	// blocks, free blocks for users, inodes, free inodes
	l.func_wrap(m, "statvfs", |mut c: Caller<Wasi>, p: i32, n: i32, res: i32| {
		let a = cpath(&wpath(&mut c, p, n)?);
		let mut s: libc::statvfs = unsafe { std::mem::zeroed() };
		let e = libc_errno(unsafe { libc::statvfs(a.as_ptr(), &mut s) });
		if e != 0 {
			return Ok(e);
		}
		let bs = if s.f_frsize != 0 { s.f_frsize } else { s.f_bsize } as u64;
		let mut b = Vec::new();
		for v in [bs, s.f_blocks as u64, s.f_bfree as u64, s.f_bavail as u64, s.f_files as u64, s.f_ffree as u64] {
			b.extend(v.to_le_bytes());
		}
		put(&mut c, res, &b)?;
		Ok(0)
	})?;
	Ok(())
}

// The math module: what libm gives, for runtimes that don't carry their own
fn math(l: &mut Linker<Wasi>) -> Result<()> {
	let m = "math";
	let math1: [(&str, fn(f64) -> f64); 8] = [
		("sin", f64::sin),
		("cos", f64::cos),
		("tan", f64::tan),
		("asin", f64::asin),
		("acos", f64::acos),
		("atan", f64::atan),
		("exp", f64::exp),
		("log", f64::ln),
	];
	for (name, f) in math1 {
		l.func_wrap(m, name, f)?;
	}
	l.func_wrap(m, "atan2", f64::atan2)?;
	l.func_wrap(m, "fmod", |a: f64, b: f64| a % b)?;
	// like JS's Math.pow, which wawk & luwa were written against
	l.func_wrap(m, "pow", |a: f64, b: f64| if b.is_nan() || (a.abs() == 1.0 && b.is_infinite()) { f64::NAN } else { a.powf(b) })?;
	Ok(())
}

fn obj(w: &Wasi, h: i32) -> Option<&Obj> {
	w.objs.get((h as usize).wrapping_sub(1))?.as_ref()
}

// Keeps o, giving its handle. An error's handle is given as less than 0
fn add_obj(w: &mut Wasi, o: Obj) -> i32 {
	let neg = matches!(o, Obj::Err(_));
	let i = w.objs.iter().position(Option::is_none).unwrap_or(w.objs.len());
	if i == w.objs.len() {
		w.objs.push(None);
	}
	w.objs[i] = Some(o);
	if neg { -(i as i32 + 1) } else { i as i32 + 1 }
}

// Compiles wasm, or gives the module compiled before from the same bytes. While one thread compiles
// it, others asking for it wait for that one
pub fn compile(engine: &Engine, wasm: &[u8]) -> Result<Module> {
	type Slot = Arc<Mutex<Option<Module>>>;
	static CACHE: Mutex<BTreeMap<Vec<u8>, Slot>> = Mutex::new(BTreeMap::new());
	let slot = {
		let mut c = CACHE.lock().unwrap();
		match c.get(wasm) {
			Some(s) => s.clone(),
			None => {
				// programs wawk compiles go in too, so it's kept small
				if c.len() >= 64 {
					c.clear();
				}
				let s = Slot::default();
				c.insert(wasm.to_vec(), s.clone());
				s
			}
		}
	};
	let mut m = slot.lock().unwrap();
	if let Some(m) = &*m {
		return Ok(m.clone());
	}
	// on an error the slot stays empty, so the next to ask tries again
	let new = Module::new(engine, wasm)?;
	*m = Some(new.clone());
	Ok(new)
}

// Gives e as an extern of type ty. A func whose type differs, as when wawk's assembler puts all
// of a module's types in one rec group, is wrapped in a func of type ty that calls it
fn fit(mut s: impl AsContextMut<Data = Wasi>, e: Extern, ty: &ExternType) -> Extern {
	match (e, ty) {
		(Extern::Func(f), ExternType::Func(ft)) if !f.ty(&s).matches(ft) => {
			Func::new(&mut s, ft.clone(), move |mut c, a, r| f.call(&mut c, a, r)).into()
		}
		(e, _) => e,
	}
}

// Makes an instance of module. Imports from the system's modules are the system's, rt.* are rt's exports,
// & the rest are from's. With no rt, rt.* are from's too. __memory_base & __table_base are the two in base
fn link(mut s: impl AsContextMut<Data = Wasi>, module: &Module, rt: Option<Instance>, from: Option<Instance>, base: (i32, i32)) -> Result<Instance> {
	let sys = system(s.as_context_mut().engine());
	// set once the instance is made, so instantiate knows who called
	let me: Arc<OnceLock<Instance>> = Arc::new(OnceLock::new());
	let mut ext = Vec::new();
	for imp in module.imports() {
		let (m, n, ty) = (imp.module(), imp.name(), imp.ty());
		let e = if SYSTEM.contains(&m) {
			match sys.get(&mut s, m, n).ok() {
				Some(Extern::Func(f)) if n == "instantiate" => {
					let (me, ExternType::Func(ft)) = (me.clone(), &ty) else { wasmtime::bail!("{m}.{n} is a func") };
					Some(Extern::from(Func::new(&mut s, ft.clone(), move |mut c, a, r| {
						let prev = std::mem::replace(&mut c.data_mut().cur, me.get().copied());
						let res = f.call(&mut c, a, r);
						c.data_mut().cur = prev;
						res
					})))
				}
				e => e,
			}
		} else if let "__memory_base" | "__table_base" = n {
			let b = if n == "__memory_base" { base.0 } else { base.1 };
			Some(Global::new(&mut s, GlobalType::new(ValType::I32, Mutability::Const), Val::I32(b))?.into())
		} else {
			let i = if m == "rt" { rt.or(from) } else { from };
			i.and_then(|i| i.get_export(&mut s, n))
		};
		match e {
			Some(e) => ext.push(fit(&mut s, e, &ty)),
			None => wasmtime::bail!("no import {m}.{n}"),
		}
	}
	let i = Instance::new(&mut s, module, &ext)?;
	let _ = me.set(i);
	Ok(i)
}

// The program file for a command name: $WAXBIN/NAME or NAME.wasm.
// A path with a / is tried as is (from dir cwd), then with .wasm
// With $WAXBIN set, /bin/NAME is $WAXBIN/NAME, so #!/bin/awk scripts run on Linux too
pub fn find(name: &OsStr, cwd: &std::path::Path) -> Option<PathBuf> {
	let p = match name.as_bytes().strip_prefix(b"/bin/") {
		Some(n) if std::env::var_os("WAXBIN").is_some() => crate::bin().join(OsStr::from_bytes(n)),
		_ if name.as_bytes().contains(&b'/') => cwd.join(name),
		_ => crate::bin().join(name),
	};
	if p.is_file() {
		return Some(p);
	}
	let mut name = p.file_name()?.to_os_string();
	name.push(".wasm");
	let p = p.with_file_name(name);
	p.is_file().then_some(p)
}

// For a script starting "#!interp arg", the command that runs it: interp [arg] file args..
fn script(file: &PathBuf, text: &[u8], args: &[OsString]) -> Option<Vec<OsString>> {
	let line = text.strip_prefix(b"#!")?;
	let line = line[..line.iter().position(|&c| c == b'\n').unwrap_or(line.len())].trim_ascii();
	// as on Linux, all after the interpreter is one arg
	let (interp, arg) = line.split_at(line.iter().position(|&c| c == b' ' || c == b'\t').unwrap_or(line.len()));
	let arg = arg.trim_ascii();
	let mut v = vec![OsStr::from_bytes(interp).to_os_string()];
	if !arg.is_empty() {
		v.push(OsStr::from_bytes(arg).to_os_string());
	}
	v.push(file.clone().into_os_string());
	v.extend(args[1..].iter().cloned());
	Some(v)
}

// How a program ended: with this status, or by exec, with what to run in its place
pub enum End {
	Exit(i32),
	Exec(Vec<OsString>, Ctx),
}

// Runs a program to its end
pub fn run(engine: &Engine, file: &PathBuf, args: &[OsString], cx: Ctx) -> Result<End> {
	let text = std::fs::read(file)?;
	if let Some(args) = script(file, &text, args) {
		// a script's interpreter can't be a script, so this ends
		let Some(f) = find(&args[0], &cx.cwd).filter(|f| std::fs::read(f).is_ok_and(|t| !t.starts_with(b"#!"))) else {
			crate::proc::say(&cx.fds, &format!("{}: bad interpreter {}", file.display(), args[0].display()));
			return Ok(End::Exit(126));
		};
		return run(engine, &f, &args, cx);
	}
	let module = match compile(engine, &text) {
		Ok(m) => m,
		Err(e) => {
			crate::proc::say(&cx.fds, &format!("{}: {e:?}", args[0].display()));
			return Ok(End::Exit(1));
		}
	};
	cx.entry.0.uncatch();
	*cx.entry.0.args.lock().unwrap() = args.to_vec();
	let limit = Limit { held: 0, of: cx.entry.0.clone() };
	let mut wasi = Wasi {
		args: args.to_vec(),
		env: cx.env,
		cwd: cx.cwd,
		umask: cx.umask,
		entry: cx.entry,
		given: (0..cx.fds.len()).filter(|&i| cx.fds[i].is_some()).collect(),
		fds: cx.fds,
		mem: None,
		kids: cx.kids,
		next: None,
		objs: Vec::new(),
		cur: None,
		limit,
	};
	*wasi.entry.0.cwd.lock().unwrap() = wasi.cwd.clone();
	wasi.entry.0.seen.lock().unwrap().clear();
	for i in 0..wasi.fds.len() {
		show(&wasi, i);
	}
	// 3 & 4, unless it was given those
	add_fd(&mut wasi, Fd::Pre("."));
	add_fd(&mut wasi, Fd::Pre("/"));
	let mut store = Store::new(engine, wasi);
	store.limiter(|w| &mut w.limit);
	// at each tick, see proc.rs
	store.set_epoch_deadline(1);
	store.epoch_deadline_callback(|_| match crate::proc::ticked() {
		Some(n) => Err(Exit(128 + n).into()),
		None => Ok(wasmtime::UpdateDeadline::Continue(1)),
	});
	// one may have come before that
	if let Some(n) = crate::proc::ticked() {
		return Ok(End::Exit(128 + n));
	}
	let r = link(&mut store, &module, None, None, (0, 0))
		.and_then(|i| {
			store.data_mut().mem = i.get_memory(&mut store, "memory");
			i.get_typed_func::<(), ()>(&mut store, "_start")
		})
		.and_then(|f| f.call(&mut store, ()));
	crate::proc::flush();
	if store.data().next.is_some() {
		let w = store.into_data();
		let (args, env, fds) = w.next.unwrap();
		return Ok(End::Exec(args, Ctx { env, cwd: w.cwd, entry: w.entry, umask: w.umask, fds, kids: w.kids }));
	}
	let code = match r {
		Ok(()) => 0,
		Err(e) => match e.downcast_ref::<Exit>() {
			Some(Exit(c)) => *c,
			None => {
				crate::proc::say(&store.data().fds, &format!("{}: {e:?}", args[0].display()));
				1
			}
		},
	};
	Ok(End::Exit(code))
}
