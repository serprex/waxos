// The Linux syscalls waxhost makes, answered in ring 0.
// waxhost is a static musl program; its `syscall` instruction jumps to sys_entry at CPL 0.
// sysret would drop to ring 3, so sys_entry returns with popfq & jmp instead.
// It switches to the thread's kernel stack first, as the program may have data under its rsp (the red zone)
use crate::data::Data;
use crate::fs::{FIFO_SIZE, Fifo, MAX_INODES, ENOSPC, EEXIST, EINVAL, EISDIR, ELOOP, ENOENT, ENOTDIR, EPERM, Dev, Fs, Node, S_IFIFO, S_IFREG, now};
use crate::{kprintln, mem, serial, task, time};
use alloc::vec::Vec;
use core::arch::{asm, global_asm};
use core::sync::atomic::{AtomicBool, Ordering};

global_asm!(
	r#"
.section .text
// The program's registers go on this thread's kernel stack: Regs below, then the rest.
// gs points at this core's task::Cpu: its kernel stack top, then a spot for the program's rsp
.global sys_entry
sys_entry:
	mov %rsp, %gs:8
	mov %gs:0, %rsp
	pushq %gs:8
	push %r15
	push %r14
	push %r13
	push %r12
	push %rbp
	push %rbx
	push %rcx
	push %r11
	push %r9
	push %r8
	push %r10
	push %rdx
	push %rsi
	push %rdi
	push %rax
	mov %rsp, %rdi
	call sys_dispatch
sys_return:
	add $8, %rsp
	pop %rdi
	pop %rsi
	pop %rdx
	pop %r10
	pop %r8
	pop %r9
	mov (%rsp), %r11
	andq $~0x200, (%rsp)
	popfq
	pop %rcx
	pop %rbx
	pop %rbp
	pop %r12
	pop %r13
	pop %r14
	pop %r15
	pop %rsp
	# interrupts come back on only after the jmp, once we're off the kernel stack
	sti
	jmp *%rcx

// a thread made by clone starts here, with a copy of its parent's registers
.global sys_child
sys_child:
	xor %eax, %eax
	jmp sys_return
"#,
	options(att_syntax)
);

// how many words sys_entry pushes
pub const FRAME: usize = 16;

unsafe extern "C" {
	fn sys_entry();
}

#[repr(C)]
struct Regs {
	nr: usize,
	a: [usize; 6],
}

const ENOSYS: isize = 38;
const ENXIO: isize = 6;
const EAGAIN: isize = 11;
const EINTR: isize = 4;
const EBADF: isize = 9;
const ENOMEM: isize = 12;
const EFAULT: isize = 14;
const ENOTTY: isize = 25;
const ECHILD: isize = 10;
const ESPIPE: isize = 29;
const EPIPE: isize = 32;
const ERANGE: isize = 34;

const AT_FDCWD: isize = -100;
// a write this small to a fifo goes in whole
const PIPE_BUF: usize = 4096;
const O_NONBLOCK: usize = 0x800;
const O_APPEND: usize = 0x400;

enum Fd {
	Con,
	// a device in /dev, but not the tty, which opens as Con
	Dev { dev: Dev, ino: usize },
	// nb is O_NONBLOCK, which only does something for a fifo
	File { ino: usize, pos: usize, append: bool, r: bool, w: bool, nb: bool },
	Dir { ino: usize, pos: usize },
}

struct Sys {
	fs: Fs,
	fds: Vec<Option<Fd>>,
	cwd: usize,
	cwd_path: Vec<u8>,
	rand: u64,
	warned: [bool; 512],
	// the bits taken off a new file's mode
	umask: u32,
}

static mut SYS: Option<Sys> = None;
static STRACE: AtomicBool = AtomicBool::new(false);

#[allow(static_mut_refs)]
fn sys() -> &'static mut Sys {
	// SAFETY: only core 0 comes here, with interrupts off. Threads switch only in task.rs, never while this is held
	unsafe { SYS.as_mut().unwrap() }
}

const MSR_EFER: u32 = 0xc000_0080;
const MSR_STAR: u32 = 0xc000_0081;
const MSR_LSTAR: u32 = 0xc000_0082;
const MSR_FMASK: u32 = 0xc000_0084;
const MSR_FS_BASE: u32 = 0xc000_0100;

pub unsafe fn wrmsr(msr: u32, v: u64) {
	unsafe { asm!("wrmsr", in("ecx") msr, in("eax") v as u32, in("edx") (v >> 32) as u32) };
}

pub unsafe fn rdmsr(msr: u32) -> u64 {
	let (lo, hi): (u32, u32);
	unsafe { asm!("rdmsr", in("ecx") msr, out("eax") lo, out("edx") hi) };
	lo as u64 | (hi as u64) << 32
}

pub fn init(fs: Fs, strace: bool) {
	unsafe {
		SYS = Some(Sys {
			fs,
			fds: alloc::vec![Some(Fd::Con), Some(Fd::Con), Some(Fd::Con)],
			cwd: 0,
			cwd_path: b"/".into(),
			rand: time::rdtsc() | 1,
			warned: [false; 512],
			umask: 0o022,
		});
	}
	STRACE.store(strace, Ordering::Relaxed);
	init_core();
}

// Has this core's syscall instruction come here
pub fn init_core() {
	unsafe {
		wrmsr(MSR_EFER, rdmsr(MSR_EFER) | 1);
		// syscall loads cs 0x08 & ss 0x10, the kernel's
		wrmsr(MSR_STAR, 0x08 << 32);
		wrmsr(MSR_LSTAR, sys_entry as *const () as u64);
		// clear TF, DF & IF on entry: no interrupts in the kernel
		wrmsr(MSR_FMASK, 0x700);
	}
}

// A copy of the file at path, in pages of its own from mem::alloc
pub fn image(path: &[u8]) -> Option<&'static [u8]> {
	let s = sys();
	let ino = s.fs.lookup(0, path).ok()?;
	match s.fs.node(ino) {
		Node::File(d) => {
			let b = unsafe { buf(mem::alloc(d.len())?, d.len()) };
			d.read(0, b);
			Some(b)
		}
		_ => None,
	}
}

// A C string from the program
unsafe fn cstr<'a>(p: usize) -> Result<&'a [u8], isize> {
	if p == 0 {
		return Err(EFAULT);
	}
	Ok(unsafe { core::ffi::CStr::from_ptr(p as *const core::ffi::c_char) }.to_bytes())
}

unsafe fn buf<'a>(p: usize, n: usize) -> &'a mut [u8] {
	if n == 0 { &mut [] } else { unsafe { core::slice::from_raw_parts_mut(p as *mut u8, n) } }
}

unsafe fn put<T>(p: usize, v: T) {
	unsafe { (p as *mut T).write_unaligned(v) };
}

// whether syscalls are logged
pub fn strace() -> bool {
	STRACE.load(Ordering::Relaxed)
}

const MAP_FIXED: usize = 0x10;
const MAP_ANON: usize = 0x20;
const MAP_FIXED_NOREPLACE: usize = 0x100000;

#[unsafe(no_mangle)]
extern "C" fn sys_dispatch(r: &Regs) -> isize {
	task::charge(true);
	let res = unsafe { task::call(r.nr, r.a, r as *const Regs as *const usize).or_else(|| local(r.nr, r.a)) };
	let res = res.unwrap_or_else(|| ask(r.nr, r.a));
	let v = match res {
		Ok(v) => v as isize,
		Err(e) => -e,
	};
	if strace() {
		kprintln!("[{} sys {} {:x?} = {}]", crate::cores::me(), r.nr, &r.a, v);
	}
	task::charge(false);
	v
}

// A syscall for core 0, which may have to be tried a few times
pub struct Call {
	nr: usize,
	a: [usize; 6],
	// when poll gives up
	until: u64,
	// when a read began
	since: u64,
	// a fifo just opened, waiting for its other end: the fd, inode, whether that's a writer, & opens before
	opened: Option<(usize, usize, bool, Option<usize>)>,
}

// Has core 0 do a syscall, & waits for it
pub fn ask(nr: usize, a: [usize; 6]) -> Result<usize, isize> {
	let ms = a[2] as i32;
	let until = if nr != 7 || ms < 0 { u64::MAX } else { time::mono_ns() + ms as u64 * 1_000_000 };
	let since = if matches!(nr, 0 | 17 | 19) { time::mono_ns() } else { 0 };
	let mut c = Call { nr, a, until, since, opened: None };
	let res = loop {
		let r = if crate::cores::me() == 0 { unsafe { turn(&mut c) } } else { task::ask(&mut c) };
		match r {
			Some(r) => break r,
			None if task::interrupted() => {
				// a fifo that waited for its other end was open already
				if let Some((fd, ..)) = c.opened {
					let _ = ask(3, [fd, 0, 0, 0, 0, 0]);
				}
				break Err(EINTR);
			}
			None => task::nap(),
		}
	};
	// new memory is cleared here, not on core 0, which others wait for
	if let (9, Ok(at)) = (nr, res) {
		if a[3] & (MAP_FIXED | MAP_FIXED_NOREPLACE) == 0 && a[3] & MAP_ANON != 0 {
			unsafe { core::ptr::write_bytes(at as *mut u8, 0, mem::round(a[1])) };
		}
	}
	res
}

// Does the call, on core 0. None if it would have to wait: nothing's done then, & it's to be tried again
pub unsafe fn turn(c: &mut Call) -> Option<Result<usize, isize>> {
	let (nr, a) = (c.nr, c.a);
	let s = sys();
	// opening a fifo to read waits for a writer, & to write for a reader
	if let Some((fd, ino, write, seen)) = c.opened {
		let opens = s.fifo(ino).map(|f| f.opens[write as usize]);
		return (s.ends(ino, write) > 0 || opens != seen).then_some(Ok(fd));
	}
	if matches!(nr, 0 | 17 | 19) {
		// the console waits for a line, or keys. For readv we don't look how much it asks for
		let n = if nr == 19 { usize::MAX } else { a[2] };
		if s.is_con(a[0]) && !unsafe { (*core::ptr::addr_of_mut!(serial::TTY)).ready(n, c.since) } {
			return None;
		}
		// a fifo waits for something written, or for no writers
		if let Some(ino) = s.fifo_fd(a[0]) {
			if s.fifo_waits(ino) {
				return s.nonblock(a[0]).then_some(Err(EAGAIN));
			}
		}
	}
	// writing a fifo waits for room, or for no readers
	if matches!(nr, 1 | 18 | 20) {
		if let Some(ino) = s.fifo_fd(a[0]) {
			let n = if nr == 20 { 1 } else { a[2].min(PIPE_BUF) };
			if s.ends(ino, false) > 0 && s.fifo(ino).is_some_and(|f| FIFO_SIZE - f.buf.len() < n) {
				return s.nonblock(a[0]).then_some(Err(EAGAIN));
			}
		}
	}
	// sigtimedwait: waits for a key that's a signal
	if nr == 128 {
		let t = unsafe { &mut *core::ptr::addr_of_mut!(serial::TTY) };
		t.poll();
		return t.signal.take().map(|n| {
			// musl's sigwait takes the number from the siginfo
			if a[1] != 0 {
				unsafe { put(a[1], n as i32) };
			}
			Ok(n)
		});
	}
	// poll waits until a fd is ready or the time in ms is up; less than 0 is forever
	if nr == 7 && (0..a[1]).all(|i| unsafe { s.polled(a[0] + i * 8) } == 0) && time::mono_ns() < c.until {
		return None;
	}
	let res = unsafe { s.call(nr, a) };
	s.sweep();
	if let (2 | 257, Ok(fd)) = (nr, res) {
		if let Some((ino, write)) = s.fifo_alone(fd) {
			if s.nonblock(fd) {
				if write {
					return Some(res);
				}
				s.close(fd);
				return Some(Err(ENXIO));
			}
			c.opened = Some((fd, ino, write, s.fifo(ino).map(|f| f.opens[write as usize])));
			return None;
		}
	}
	Some(res)
}

// The syscalls any core answers by itself. None for the others
unsafe fn local(nr: usize, a: [usize; 6]) -> Option<Result<usize, isize>> {
	unsafe {
		Some(match nr {
			10 => Ok(0),
			// no brk: musl's malloc then uses mmap
			12 => Err(ENOMEM),
			13 => {
				if a[2] != 0 {
					put(a[2], [0u64; 4]);
				}
				Ok(0)
			}
			14 => {
				if a[2] != 0 {
					put(a[2], 0u64);
				}
				Ok(0)
			}
			15 => Err(ENOSYS),
			// mremap: musl then copies
			25 => Err(ENOSYS),
			28 => {
				// MADV_DONTNEED gives zero pages
				if a[2] == 4 {
					core::ptr::write_bytes(a[0] as *mut u8, 0, a[1]);
				}
				Ok(0)
			}
			39 => Ok(1),
			110 => Ok(0),
			231 => crate::exit(a[0] as i32),
			// kill, tkill, tgkill: there are no handlers. SIGUSR1 ends a thread's wait, as waxhost has one that
			// does nothing. Others end us, as in abort(), which would go on to hlt: in ring 0 that stops the CPU for good
			62 | 200 | 234 => {
				let sig = if nr == 234 { a[2] } else { a[1] };
				if sig == 10 && nr != 62 {
					task::interrupt(if nr == 234 { a[1] } else { a[0] });
					return Some(Ok(0));
				}
				if sig == 0 {
					return Some(Ok(0));
				}
				kprintln!("waxos: killed by signal {sig}");
				crate::exit(128 + sig as i32)
			}
			96 => {
				let ns = time::unix_ns();
				put(a[0], [ns / 1_000_000_000, ns % 1_000_000_000 / 1000]);
				Ok(0)
			}
			158 => match a[0] {
				0x1002 => {
					wrmsr(MSR_FS_BASE, a[1] as u64);
					Ok(0)
				}
				0x1003 => {
					put(a[1], rdmsr(MSR_FS_BASE));
					Ok(0)
				}
				_ => Err(EINVAL),
			},
			204 => {
				put(a[2], 1u64);
				Ok(8)
			}
			228 => {
				let ns = if a[0] == 0 || a[0] == 5 || a[0] == 8 { time::unix_ns() } else { time::mono_ns() };
				put(a[1], [ns / 1_000_000_000, ns % 1_000_000_000]);
				Ok(0)
			}
			229 => {
				if a[1] != 0 {
					put(a[1], [0u64, 1]);
				}
				Ok(0)
			}
			_ => return None,
		})
	}
}

impl Sys {
	// Frees removed files that no fd has open & that aren't the current dir
	fn sweep(&mut self) {
		let Sys { fs, fds, cwd, .. } = self;
		fs.sweep(|ino| {
			*cwd == ino
				|| fds.iter().flatten().any(|f| match f {
					Fd::Con => false,
					Fd::Dev { ino: i, .. } | Fd::File { ino: i, .. } | Fd::Dir { ino: i, .. } => *i == ino,
				})
		});
	}

	fn is_con(&mut self, fd: usize) -> bool {
		matches!(self.fd(fd), Ok(Fd::Con))
	}

	fn fd(&mut self, fd: usize) -> Result<&mut Fd, isize> {
		self.fds.get_mut(fd).and_then(|f| f.as_mut()).ok_or(EBADF)
	}

	fn newfd(&mut self, f: Fd, min: usize) -> usize {
		if let Some(i) = (min..self.fds.len()).find(|&i| self.fds[i].is_none()) {
			self.fds[i] = Some(f);
			return i;
		}
		while self.fds.len() < min {
			self.fds.push(None);
		}
		self.fds.push(Some(f));
		self.fds.len() - 1
	}

	// The directory a relative path starts from
	fn base(&mut self, dirfd: usize, path: &[u8]) -> Result<usize, isize> {
		if path.starts_with(b"/") || dirfd as isize == AT_FDCWD {
			return Ok(self.cwd);
		}
		match self.fd(dirfd)? {
			Fd::Dir { ino, .. } => Ok(*ino),
			_ => Err(ENOTDIR),
		}
	}

	// a file fd's inode, position & whether it reads or writes; Ok(None) for the console.
	// read & write handle devices before asking
	fn filefd(&mut self, fd: usize) -> Result<Option<(usize, usize, bool, bool, bool)>, isize> {
		match self.fd(fd)? {
			Fd::Con => Ok(None),
			Fd::Dev { .. } => Err(EINVAL),
			Fd::Dir { .. } => Err(EISDIR),
			&mut Fd::File { ino, pos, append, r, w, .. } => Ok(Some((ino, pos, append, r, w))),
		}
	}

	fn setpos(&mut self, fd: usize, to: usize) {
		if let Ok(Fd::File { pos, .. }) = self.fd(fd) {
			*pos = to;
		}
	}

	fn read(&mut self, fd: usize, b: &mut [u8], at: Option<usize>) -> Result<usize, isize> {
		if let &mut Fd::Dev { dev, .. } = self.fd(fd)? {
			match dev {
				Dev::Null | Dev::Tty => return Ok(0),
				Dev::Zero | Dev::Full => b.fill(0),
				Dev::Random => self.random(b),
			}
			return Ok(b.len());
		}
		let Some((ino, pos, _, r, _)) = self.filefd(fd)? else {
			return Ok(unsafe { (*core::ptr::addr_of_mut!(serial::TTY)).read(b) });
		};
		if !r {
			return Err(EBADF);
		}
		let p = at.unwrap_or(pos);
		self.fs.inode(ino).atime = now();
		let data = match self.fs.node(ino) {
			Node::File(d) => d,
			Node::Fifo(f) => {
				let n = b.len().min(f.buf.len());
				b[..n].copy_from_slice(&f.buf[..n]);
				f.buf.drain(..n);
				return Ok(n);
			}
			_ => return Err(EISDIR),
		};
		let n = data.read(p, b);
		if at.is_none() {
			self.setpos(fd, p + n);
		}
		Ok(n)
	}

	fn write(&mut self, fd: usize, b: &[u8], at: Option<usize>) -> Result<usize, isize> {
		if let Fd::Dev { dev, .. } = self.fd(fd)? {
			return if let Dev::Full = dev { Err(ENOSPC) } else { Ok(b.len()) };
		}
		let Some((ino, pos, append, _, w)) = self.filefd(fd)? else {
			serial::write(b);
			return Ok(b.len());
		};
		if !w {
			return Err(EBADF);
		}
		let readers = self.ends(ino, false);
		let t = now();
		let i = self.fs.inode(ino);
		i.mtime = t;
		i.ctime = t;
		let data = match &mut i.node {
			Node::File(d) => d,
			Node::Fifo(_) if readers == 0 => return Err(EPIPE),
			Node::Fifo(_) if mem::heap_tight() => return Err(ENOSPC),
			Node::Fifo(f) => {
				let n = b.len().min(FIFO_SIZE - f.buf.len());
				f.buf.extend_from_slice(&b[..n]);
				return Ok(n);
			}
			_ => return Err(EISDIR),
		};
		let p = at.unwrap_or(if append { data.len() } else { pos });
		let n = data.write(p, b)?;
		if at.is_none() {
			self.setpos(fd, p + n);
		}
		Ok(n)
	}

	fn open(&mut self, dirfd: usize, path: &[u8], flags: usize, mode: usize) -> Result<usize, isize> {
		const O_CREAT: usize = 0x40;
		const O_EXCL: usize = 0x80;
		const O_TRUNC: usize = 0x200;
		let nb = flags & O_NONBLOCK != 0;
		const O_DIRECTORY: usize = 0x10000;
		const O_NOFOLLOW: usize = 0x20000;
		if path == b"/dev/stdin" || path == b"/dev/stdout" || path == b"/dev/stderr" {
			return Ok(self.newfd(Fd::Con, 0));
		}
		let base = self.base(dirfd, path)?;
		let follow = flags & (O_NOFOLLOW | O_EXCL) == 0;
		let ino = match self.fs.lookup_at(base, path, follow) {
			Ok(_) if flags & O_CREAT != 0 && flags & O_EXCL != 0 => return Err(EEXIST),
			Ok(i) => i,
			Err(ENOENT) if flags & O_CREAT != 0 => self.fs.create(base, path, false, mode as u32 & !self.umask)?,
			Err(e) => return Err(e),
		};
		let acc = flags & 3;
		let f = match self.fs.node(ino) {
			Node::Dir(_) if acc != 0 => return Err(EISDIR),
			Node::Dir(_) => Fd::Dir { ino, pos: 0 },
			Node::Link(_) => return Err(ELOOP),
			_ if flags & O_DIRECTORY != 0 => return Err(ENOTDIR),
			Node::Fifo(f) => {
				f.opens[0] += (acc != 1) as usize;
				f.opens[1] += (acc != 0) as usize;
				Fd::File { ino, pos: 0, append: false, r: acc != 1, w: acc != 0, nb }
			}
			Node::Dev(Dev::Tty) => Fd::Con,
			&mut Node::Dev(dev) => Fd::Dev { dev, ino },
			Node::File(data) => {
				if flags & O_TRUNC != 0 && acc != 0 && data.len() > 0 {
					data.resize(0)?;
					let t = now();
					let i = self.fs.inode(ino);
					i.mtime = t;
					i.ctime = t;
				}
				Fd::File { ino, pos: 0, append: flags & O_APPEND != 0, r: acc != 1, w: acc != 0, nb }
			}
		};
		Ok(self.newfd(f, 0))
	}

	// struct stat, 144 bytes
	fn stat(&mut self, f: Option<usize>, out: usize) -> Result<usize, isize> {
		let mut st = [0u64; 18];
		st[7] = 4096; // st_blksize
		let Some(ino) = f else {
			// the console
			let t = now();
			st[2] = 1;
			st[3] = 0o20620;
			st[5] = 0x401; // st_rdev
			for k in [9, 11, 13] {
				st[k] = t / 1_000_000_000;
				st[k + 1] = t % 1_000_000_000;
			}
			unsafe { put(out, st) };
			return Ok(0);
		};
		// a dir has a name in its parent, "." & each subdir's ".."
		let subdirs = match self.fs.node(ino) {
			Node::Dir(d) => Some(d.values().copied().collect::<Vec<_>>()),
			_ => None,
		};
		let nlink = match subdirs {
			_ if self.fs.inode(ino).nlink == 0 => 0,
			Some(v) => 2 + v.iter().filter(|&&c| matches!(self.fs.node(c), Node::Dir(_))).count() as u64,
			None => self.fs.inode(ino).nlink as u64,
		};
		let i = self.fs.inode(ino);
		let size = match &i.node {
			Node::File(d) => d.len(),
			Node::Dir(_) => 4096,
			Node::Link(t) => t.len(),
			Node::Fifo(_) | Node::Dev(_) => 0,
		} as u64;
		st[0] = 1; // st_dev
		st[1] = ino as u64 + 1; // st_ino
		st[2] = nlink;
		st[3] = (i.kind() | i.mode) as u64 | (i.uid as u64) << 32; // st_mode & st_uid
		st[4] = i.gid as u64;
		if let Node::Dev(d) = i.node {
			st[5] = d.rdev();
		}
		st[6] = size;
		// st_blocks: a file's holes take none
		st[8] = match &i.node {
			Node::File(d) => (d.pages() * mem::PAGE / 512) as u64,
			_ => size.div_ceil(512),
		};
		for (k, t) in [(9, i.atime), (11, i.mtime), (13, i.ctime)] {
			st[k] = t / 1_000_000_000;
			st[k + 1] = t % 1_000_000_000;
		}
		unsafe { put(out, st) };
		Ok(0)
	}

	fn fdstat(&mut self, fd: usize, out: usize) -> Result<usize, isize> {
		let ino = match self.fd(fd)? {
			Fd::Con => None,
			Fd::File { ino, .. } | Fd::Dir { ino, .. } | Fd::Dev { ino, .. } => Some(*ino),
		};
		self.stat(ino, out)
	}

	fn getdents(&mut self, fd: usize, out: &mut [u8]) -> Result<usize, isize> {
		let Fd::Dir { ino, pos } = *self.fd(fd)? else { return Err(ENOTDIR) };
		let up = self.fs.inode(ino).parent;
		let Node::Dir(d) = self.fs.node(ino) else { return Err(ENOTDIR) };
		let names = [(&b"."[..], ino), (b"..", up)].into_iter().chain(d.iter().map(|(k, v)| (&k[..], *v)));
		let mut at = 0;
		let mut done = 0;
		let entries: Vec<(Vec<u8>, usize)> = names.skip(pos).map(|(n, i)| (n.into(), i)).collect();
		for (name, i) in entries {
			let len = (19 + name.len() + 1).div_ceil(8) * 8;
			if at + len > out.len() {
				break;
			}
			let ty = match self.fs.node(i) {
				Node::Dir(_) => 4,
				Node::File(_) => 8,
				Node::Link(_) => 10,
				Node::Fifo(_) => 1,
				Node::Dev(_) => 2,
			};
			let e = &mut out[at..at + len];
			e.fill(0);
			e[..8].copy_from_slice(&(i as u64 + 1).to_le_bytes());
			e[8..16].copy_from_slice(&((pos + done + 1) as u64).to_le_bytes());
			e[16..18].copy_from_slice(&(len as u16).to_le_bytes());
			e[18] = ty;
			e[19..19 + name.len()].copy_from_slice(&name);
			at += len;
			done += 1;
		}
		if let Ok(Fd::Dir { pos, .. }) = self.fd(fd) {
			*pos += done;
		}
		if done == 0 && at == 0 && out.len() < 280 {
			return Err(EINVAL);
		}
		Ok(at)
	}

	fn random(&mut self, b: &mut [u8]) {
		for c in b {
			self.rand ^= self.rand << 13;
			self.rand ^= self.rand >> 7;
			self.rand ^= self.rand << 17;
			*c = (self.rand ^ time::rdtsc()) as u8;
		}
	}

	fn mmap(&mut self, addr: usize, len: usize, flags: usize, fd: usize, off: usize) -> Result<usize, isize> {
		let len = mem::round(len);
		let at = if flags & (MAP_FIXED | MAP_FIXED_NOREPLACE) != 0 {
			// over memory the program already has, as fresh pages
			unsafe { core::ptr::write_bytes(addr as *mut u8, 0, len) };
			addr
		} else {
			// what isn't a file's is cleared in ask
			if flags & MAP_ANON != 0 { mem::take(len) } else { mem::alloc(len) }.ok_or(ENOMEM)?
		};
		if flags & MAP_ANON == 0 {
			// a file is copied in; changes aren't written back
			self.read(fd, unsafe { buf(at, len) }, Some(off)).inspect_err(|_| mem::free(at, at + len))?;
		}
		Ok(at)
	}

	// path made whole from the current dir, with . & .. taken out
	fn path_of(&self, path: &[u8]) -> Vec<u8> {
		let start: &[u8] = if path.starts_with(b"/") { b"" } else { &self.cwd_path };
		let mut s = Vec::new();
		for p in start.split(|&c| c == b'/').chain(path.split(|&c| c == b'/')) {
			match p {
				b"" | b"." => {}
				b".." => s.truncate(s.iter().rposition(|&c| c == b'/').unwrap_or(0)),
				p => {
					s.push(b'/');
					s.extend_from_slice(p);
				}
			}
		}
		if s.is_empty() {
			s.push(b'/');
		}
		s
	}

	unsafe fn call(&mut self, nr: usize, a: [usize; 6]) -> Result<usize, isize> {
		unsafe {
			match nr {
				0 => self.read(a[0], buf(a[1], a[2]), None),
				1 => self.write(a[0], buf(a[1], a[2]), None),
				2 => self.open(AT_FDCWD as usize, cstr(a[0])?, a[1], a[2]),
				257 => self.open(a[0], cstr(a[1])?, a[2], a[3]),
				3 => {
					self.fd(a[0])?;
					self.close(a[0]);
					Ok(0)
				}
				4 | 6 => {
					let p = cstr(a[0])?;
					let ino = self.fs.lookup_at(self.cwd, p, nr == 4)?;
					self.stat(Some(ino), a[1])
				}
				5 => self.fdstat(a[0], a[1]),
				// newfstatat; AT_EMPTY_PATH is fstat
				262 => {
					let p = cstr(a[1])?;
					if p.is_empty() && a[3] & 0x1000 != 0 {
						return self.fdstat(a[0], a[2]);
					}
					let ino = self.at(a[0], p, a[3] & 0x100 == 0)?;
					self.stat(Some(ino), a[2])
				}
				8 => {
					let (off, whence) = (a[1] as isize, a[2]);
					let fs = &mut self.fs;
					let f = self.fds.get_mut(a[0]).and_then(|f| f.as_mut()).ok_or(EBADF)?;
					// seeking a device does nothing, as on Linux
					if let Fd::Dev { .. } = f {
						return Ok(0);
					}
					let Fd::File { ino, pos, .. } = f else { return Err(ESPIPE) };
					let end = match fs.node(*ino) {
						Node::File(d) => d.len(),
						Node::Fifo(_) => return Err(ESPIPE),
						_ => 0,
					};
					let to = match whence {
						0 => off,
						1 => *pos as isize + off,
						2 => end as isize + off,
						_ => return Err(EINVAL),
					};
					if to < 0 {
						return Err(EINVAL);
					}
					*pos = to as usize;
					Ok(to as usize)
				}
				9 => self.mmap(a[0], a[1], a[3], a[4], a[5]),
				11 => {
					mem::free(a[0], a[0] + a[1]);
					Ok(0)
				}
				16 => {
					if !matches!(self.fd(a[0])?, Fd::Con) {
						return Err(ENOTTY);
					}
					match a[1] {
						// TCGETS: a terminal, so isatty is true
						0x5401 => {
							put(a[2], [0u8; 60]);
							put(a[2] + 12, (*core::ptr::addr_of!(serial::TTY)).modes);
							put(a[2] + 17, (*core::ptr::addr_of!(serial::TTY)).chars);
							Ok(0)
						}
						0x5402..=0x5404 => {
							(*core::ptr::addr_of_mut!(serial::TTY)).set(((a[2] + 12) as *const u32).read_unaligned(), *((a[2] + 17) as *const [u8; 12]));
							Ok(0)
						}
						// TIOCGWINSZ: a serial line can't tell, but a program may have
						0x5413 => {
							put(a[2], (*core::ptr::addr_of!(serial::TTY)).size);
							Ok(0)
						}
						// TIOCSWINSZ
						0x5414 => {
							(*core::ptr::addr_of_mut!(serial::TTY)).resize((a[2] as *const [u16; 4]).read_unaligned());
							Ok(0)
						}
						_ => Err(ENOTTY),
					}
				}
				// less than 0
				17 | 18 if a[3] as isize <= -1 => Err(EINVAL),
				17 => self.read(a[0], buf(a[1], a[2]), Some(a[3])),
				18 => self.write(a[0], buf(a[1], a[2]), Some(a[3])),
				19 | 20 => {
					let mut total = 0;
					for i in 0..a[2] {
						let (p, n) = ((a[1] + i * 16) as *const usize).cast::<[usize; 2]>().read_unaligned().into();
						let got = if nr == 19 { self.read(a[0], buf(p, n), None)? } else { self.write(a[0], buf(p, n), None)? };
						total += got;
						if got < n {
							break;
						}
					}
					Ok(total)
				}
				21 => self.fs.lookup(self.cwd, cstr(a[0])?).map(|_| 0),
				269 | 439 => {
					let p = cstr(a[1])?;
					let base = self.base(a[0], p)?;
					self.fs.lookup(base, p).map(|_| 0)
				}
				7 => {
					// poll: sys_dispatch did the waiting
					let mut n = 0;
					for i in 0..a[1] {
						let r = self.polled(a[0] + i * 8);
						put(a[0] + i * 8 + 6, r);
						n += (r != 0) as usize;
					}
					Ok(n)
				}
				32 => {
					let f = self.dupfd(a[0])?;
					Ok(self.newfd(f, 0))
				}
				33 | 292 => {
					let f = self.dupfd(a[0])?;
					while self.fds.len() <= a[1] {
						self.fds.push(None);
					}
					self.close(a[1]);
					self.fds[a[1]] = Some(f);
					Ok(a[1])
				}
				61 => Err(ECHILD),
				63 => {
					let mut u = [[0u8; 65]; 6];
					for (f, v) in u.iter_mut().zip(["waxos", "waxos", "0.1.0", "wasm in ring 0", "x86_64", ""]) {
						f[..v.len()].copy_from_slice(v.as_bytes());
					}
					put(a[0], u);
					Ok(0)
				}
				72 => match a[1] {
					0 | 1030 => {
						let f = self.dupfd(a[0])?;
						Ok(self.newfd(f, a[2]))
					}
					4 => {
						if let Fd::File { nb, append, .. } = self.fd(a[0])? {
							*nb = a[2] & O_NONBLOCK != 0;
							*append = a[2] & O_APPEND != 0;
						}
						Ok(0)
					}
					1 | 2 => self.fd(a[0]).map(|_| 0),
					3 => self.fd(a[0]).map(|f| match f {
						Fd::Dir { .. } => 0o200000,
						Fd::File { nb, append, .. } => 2 | if *nb { O_NONBLOCK } else { 0 } | if *append { O_APPEND } else { 0 },
						_ => 2,
					}),
					_ => Err(EINVAL),
				},
				74 | 75 => Ok(0),
				77 => {
					let Fd::File { ino, .. } = *self.fd(a[0])? else { return Err(EINVAL) };
					self.truncate(ino, a[1])
				}
				79 => {
					let p = &self.cwd_path;
					if p.len() + 1 > a[1] {
						return Err(ERANGE);
					}
					let b = buf(a[0], p.len() + 1);
					b[..p.len()].copy_from_slice(p);
					b[p.len()] = 0;
					Ok(a[0])
				}
				80 => {
					let p = cstr(a[0])?;
					let ino = self.fs.lookup(self.cwd, p)?;
					if !matches!(self.fs.node(ino), Node::Dir(_)) {
						return Err(ENOTDIR);
					}
					self.cwd_path = self.path_of(p);
					self.cwd = ino;
					Ok(0)
				}
				82 => self.fs.rename(self.cwd, cstr(a[0])?, cstr(a[1])?).map(|_| 0),
				264 | 316 => {
					let (f, t) = (cstr(a[1])?, cstr(a[3])?);
					let (fb, tb) = (self.base(a[0], f)?, self.base(a[2], t)?);
					if fb != tb {
						return Err(EINVAL);
					}
					self.fs.rename(fb, f, t).map(|_| 0)
				}
				83 => self.fs.create(self.cwd, cstr(a[0])?, true, a[1] as u32 & !self.umask).map(|_| 0),
				258 => {
					let p = cstr(a[1])?;
					let base = self.base(a[0], p)?;
					self.fs.create(base, p, true, a[2] as u32 & !self.umask).map(|_| 0)
				}
				84 => self.fs.remove(self.cwd, cstr(a[0])?, true).map(|_| 0),
				87 => self.fs.remove(self.cwd, cstr(a[0])?, false).map(|_| 0),
				263 => {
					let p = cstr(a[1])?;
					let base = self.base(a[0], p)?;
					self.fs.remove(base, p, a[2] & 0x200 != 0).map(|_| 0)
				}
				89 => self.readlink(AT_FDCWD as usize, cstr(a[0])?, buf(a[1], a[2])),
				267 => self.readlink(a[0], cstr(a[1])?, buf(a[2], a[3])),
				86 => self.fs.link(self.cwd, cstr(a[0])?, cstr(a[1])?, false).map(|_| 0),
				265 => {
					let (f, t) = (cstr(a[1])?, cstr(a[3])?);
					let (fb, tb) = (self.base(a[0], f)?, self.base(a[2], t)?);
					if fb != tb {
						return Err(EINVAL);
					}
					// AT_SYMLINK_FOLLOW
					self.fs.link(fb, f, t, a[4] & 0x400 != 0).map(|_| 0)
				}
				88 => self.fs.make(self.cwd, cstr(a[1])?, Node::Link(cstr(a[0])?.into()), 0o777).map(|_| 0),
				266 => {
					let p = cstr(a[2])?;
					let base = self.base(a[1], p)?;
					self.fs.make(base, p, Node::Link(cstr(a[0])?.into()), 0o777).map(|_| 0)
				}
				90 => self.chmod(AT_FDCWD as usize, a[0], a[1], 0),
				91 => {
					let ino = self.fd_ino(a[0])?;
					self.set_mode(ino, a[1])
				}
				268 => self.chmod(a[0], a[1], a[2], 0),
				452 => self.chmod(a[0], a[1], a[2], a[3]),
				92 | 94 => self.chown(AT_FDCWD as usize, a[0], a[1], a[2], if nr == 94 { 0x100 } else { 0 }),
				93 => {
					let ino = self.fd_ino(a[0])?;
					self.set_owner(ino, a[1], a[2])
				}
				260 => self.chown(a[0], a[1], a[2], a[3], a[4]),
				95 => {
					let old = self.umask;
					self.umask = a[0] as u32 & 0o777;
					Ok(old as usize)
				}
				133 => self.mknod(AT_FDCWD as usize, cstr(a[0])?, a[1], a[2]),
				259 => self.mknod(a[0], cstr(a[1])?, a[2], a[3]),
				76 => {
					let ino = self.fs.lookup(self.cwd, cstr(a[0])?)?;
					self.truncate(ino, a[1])
				}
				280 => {
					let ino = if a[1] == 0 { self.fd_ino(a[0])? } else { self.at(a[0], cstr(a[1])?, a[3] & 0x100 == 0)? };
					let ts = if a[2] == 0 { None } else { Some((a[2] as *const [[u64; 2]; 2]).read_unaligned()) };
					self.set_times(ino, ts)
				}
				137 | 138 => {
					if nr == 137 {
						self.fs.lookup(self.cwd, cstr(a[0])?)?;
					} else {
						self.fd(a[0])?;
					}
					self.statfs(a[1])
				}
				97 | 302 => {
					// getrlimit & prlimit64: no limits, but a stack of 8 MiB
					let (res, old) = if nr == 97 { (a[0], a[1]) } else { (a[1], a[3]) };
					if old != 0 {
						let cur = if res == 3 { 8u64 << 20 } else { u64::MAX };
						put(old, [cur, u64::MAX]);
					}
					Ok(0)
				}
				// sysinfo: total & free memory in bytes
				99 => {
					let mut s = [0u64; 14];
					s[4] = mem::MAPPED as u64;
					s[5] = mem::free_bytes() as u64;
					s[13] = 1;
					put(a[0], s);
					Ok(0)
				}
				102 | 104 | 107 | 108 => Ok(0),
				131 => {
					if a[1] != 0 {
						put(a[1], [0u64, 2, 0]);
					}
					Ok(0)
				}
				217 => self.getdents(a[0], buf(a[1], a[2])),
				318 => {
					self.random(buf(a[0], a[1]));
					Ok(a[1])
				}
				// no processes, pipes or signals: waxhost runs programs on threads of its own
				57 | 58 | 59 | 293 | 22 | 435 => Err(ENOSYS),
				// statx, rseq, membarrier, memfd_create: the callers fall back
				332 | 334 | 324 | 319 => Err(ENOSYS),
				_ => {
					if !self.warned.get(nr).copied().unwrap_or(true) {
						self.warned[nr] = true;
						kprintln!("[waxos: syscall {nr} isn't done, args {a:x?}]");
					}
					Err(ENOSYS)
				}
			}
		}
	}

	// The inode path names from dirfd, following a symlink at its end if follow
	fn at(&mut self, dirfd: usize, path: &[u8], follow: bool) -> Result<usize, isize> {
		let base = self.base(dirfd, path)?;
		self.fs.lookup_at(base, path, follow)
	}

	// a file or dir fd's inode
	fn fd_ino(&mut self, fd: usize) -> Result<usize, isize> {
		match self.fd(fd)? {
			Fd::File { ino, .. } | Fd::Dir { ino, .. } | Fd::Dev { ino, .. } => Ok(*ino),
			_ => Err(EINVAL),
		}
	}

	// What's ready of the pollfd at p: fd i32, events u16. 1 is to read, 4 to write,
	// 0x10 that a fifo's writers are gone, 0x20 a bad fd
	unsafe fn polled(&mut self, p: usize) -> u16 {
		let (fd, ev) = unsafe { ((p as *const i32).read_unaligned(), ((p + 4) as *const u16).read_unaligned()) };
		if fd < 0 {
			return 0;
		}
		let fd = fd as usize;
		if self.fd(fd).is_err() {
			return 0x20;
		}
		let read = if ev & 1 == 0 {
			0
		} else if self.is_con(fd) {
			unsafe { (*core::ptr::addr_of_mut!(serial::TTY)).poll() as u16 }
		} else if let Some(ino) = self.fifo_fd(fd) {
			let gone = self.ends(ino, true) == 0;
			match self.fifo(ino) {
				Some(f) if !f.buf.is_empty() => 1,
				_ if gone => 0x10,
				_ => 0,
			}
		} else {
			1
		};
		// a fifo takes more when there's room. 8 is that its readers are gone
		let write = match self.fifo_fd(fd) {
			Some(ino) if ev & 4 != 0 => {
				if self.ends(ino, false) == 0 {
					8
				} else if self.fifo(ino).is_some_and(|f| FIFO_SIZE - f.buf.len() >= PIPE_BUF) {
					4
				} else {
					0
				}
			}
			_ => ev & 4,
		};
		read | write
	}

	// the inode of a fd on a fifo
	fn fifo_fd(&mut self, fd: usize) -> Option<usize> {
		let Ok(&mut Fd::File { ino, .. }) = self.fd(fd) else { return None };
		matches!(self.fs.node(ino), Node::Fifo(_)).then_some(ino)
	}

	fn nonblock(&mut self, fd: usize) -> bool {
		matches!(self.fd(fd), Ok(Fd::File { nb: true, .. }))
	}

	fn fifo(&mut self, ino: usize) -> Option<&mut Fifo> {
		match self.fs.nodes.get_mut(ino)?.as_mut()?.node {
			Node::Fifo(ref mut f) => Some(f),
			_ => None,
		}
	}

	// whether a read of fifo ino has to wait: nothing's there, but it may come
	fn fifo_waits(&mut self, ino: usize) -> bool {
		self.fifo(ino).is_some_and(|f| f.buf.is_empty()) && self.ends(ino, true) > 0
	}

	// how many fds have ino open to write, or to read
	fn ends(&self, ino: usize, write: bool) -> usize {
		self.fds.iter().filter(|f| matches!(f, Some(Fd::File { ino: i, r, w, .. }) if *i == ino && if write { *w } else { *r })).count()
	}

	// for a fd just opened on a fifo with no one at the other end: its inode, & whether that's a writer
	fn fifo_alone(&mut self, fd: usize) -> Option<(usize, bool)> {
		let ino = self.fifo_fd(fd)?;
		let Ok(&mut Fd::File { r, w, .. }) = self.fd(fd) else { return None };
		(r != w && self.ends(ino, r) == 0).then_some((ino, r))
	}

	// Closes fd if it's open. What's left in a fifo goes with the last fd on it
	fn close(&mut self, fd: usize) {
		let ino = self.fifo_fd(fd);
		self.fds[fd] = None;
		if let Some(ino) = ino {
			if self.ends(ino, true) + self.ends(ino, false) == 0 {
				if let Some(f) = self.fifo(ino) {
					f.buf = Vec::new();
				}
			}
		}
	}

	// Where the dir open at fd is now
	fn dir_path(&mut self, fd: usize) -> Result<Vec<u8>, isize> {
		let Fd::Dir { mut ino, .. } = *self.fd(fd)? else { return Err(ENOENT) };
		let mut names = Vec::new();
		loop {
			let up = self.fs.inode(ino).parent;
			if up == ino {
				break;
			}
			let Node::Dir(d) = self.fs.node(up) else { return Err(ENOTDIR) };
			// one that was removed has no name
			names.push(d.iter().find(|(_, i)| **i == ino).ok_or(ENOENT)?.0.clone());
			ino = up;
		}
		let mut s = Vec::new();
		for n in names.iter().rev() {
			s.push(b'/');
			s.extend_from_slice(n);
		}
		if s.is_empty() {
			s.push(b'/');
		}
		Ok(s)
	}

	fn readlink(&mut self, dirfd: usize, path: &[u8], out: &mut [u8]) -> Result<usize, isize> {
		// the only part of /proc there is
		if let Some(n) = path.strip_prefix(b"/proc/self/fd/") {
			let fd = core::str::from_utf8(n).ok().and_then(|n| n.parse().ok()).ok_or(ENOENT)?;
			let p = self.dir_path(fd)?;
			let n = p.len().min(out.len());
			out[..n].copy_from_slice(&p[..n]);
			return Ok(n);
		}
		let ino = self.at(dirfd, path, false)?;
		let Node::Link(t) = self.fs.node(ino) else { return Err(EINVAL) };
		let n = t.len().min(out.len());
		out[..n].copy_from_slice(&t[..n]);
		Ok(n)
	}

	fn set_mode(&mut self, ino: usize, mode: usize) -> Result<usize, isize> {
		let i = self.fs.inode(ino);
		i.mode = mode as u32 & 0o7777;
		i.ctime = now();
		Ok(0)
	}

	unsafe fn chmod(&mut self, dirfd: usize, p: usize, mode: usize, flags: usize) -> Result<usize, isize> {
		let ino = self.at(dirfd, unsafe { cstr(p) }?, flags & 0x100 == 0)?;
		if let Node::Link(_) = self.fs.node(ino) {
			return Err(95); // EOPNOTSUPP, as Linux
		}
		self.set_mode(ino, mode)
	}

	// -1 for uid or gid leaves it be
	fn set_owner(&mut self, ino: usize, uid: usize, gid: usize) -> Result<usize, isize> {
		let i = self.fs.inode(ino);
		if uid as u32 != u32::MAX {
			i.uid = uid as u32;
		}
		if gid as u32 != u32::MAX {
			i.gid = gid as u32;
		}
		i.ctime = now();
		Ok(0)
	}

	unsafe fn chown(&mut self, dirfd: usize, p: usize, uid: usize, gid: usize, flags: usize) -> Result<usize, isize> {
		let p = unsafe { cstr(p) }?;
		// AT_EMPTY_PATH is fchown
		let ino = if p.is_empty() && flags & 0x1000 != 0 { self.fd_ino(dirfd)? } else { self.at(dirfd, p, flags & 0x100 == 0)? };
		self.set_owner(ino, uid, gid)
	}

	// makes a fifo, a regular file or one of the devices we have
	fn mknod(&mut self, dirfd: usize, path: &[u8], mode: usize, rdev: usize) -> Result<usize, isize> {
		let base = self.base(dirfd, path)?;
		let node = match mode as u32 & 0o170000 {
			S_IFIFO => Node::Fifo(Fifo::default()),
			0 | S_IFREG => Node::File(Data::default()),
			crate::fs::S_IFCHR => Node::Dev(Dev::from_rdev(rdev as u64).ok_or(EPERM)?),
			_ => return Err(EPERM),
		};
		self.fs.make(base, path, node, mode as u32 & !self.umask).map(|_| 0)
	}

	fn truncate(&mut self, ino: usize, len: usize) -> Result<usize, isize> {
		let t = now();
		let i = self.fs.inode(ino);
		let Node::File(d) = &mut i.node else { return Err(EINVAL) };
		d.resize(len)?;
		i.mtime = t;
		i.ctime = t;
		Ok(0)
	}

	// utimensat's times: access then modify, each seconds & ns, or none for now
	fn set_times(&mut self, ino: usize, ts: Option<[[u64; 2]; 2]>) -> Result<usize, isize> {
		const UTIME_NOW: u64 = (1 << 30) - 1;
		const UTIME_OMIT: u64 = (1 << 30) - 2;
		let t = now();
		let ts = ts.unwrap_or([[0, UTIME_NOW]; 2]);
		let i = self.fs.inode(ino);
		for (k, [s, ns]) in ts.into_iter().enumerate() {
			let v = match ns {
				UTIME_OMIT => continue,
				UTIME_NOW => t,
				ns if ns >= 1_000_000_000 => return Err(EINVAL),
				ns => s.wrapping_mul(1_000_000_000).wrapping_add(ns),
			};
			if k == 0 { i.atime = v } else { i.mtime = v }
		}
		i.ctime = t;
		Ok(0)
	}

	// struct statfs: the disk is the pages files hold & those they can still have
	fn statfs(&mut self, out: usize) -> Result<usize, isize> {
		let (used, free) = mem::file_pages();
		let (used, free) = (used as u64, free as u64);
		let mut st = [0u64; 15];
		st[0] = 0x0102_1994; // tmpfs
		st[1] = 4096;
		st[2] = used + free;
		st[3] = free;
		st[4] = free;
		st[5] = MAX_INODES as u64;
		st[6] = MAX_INODES.saturating_sub(self.fs.count()) as u64;
		st[8] = 255; // longest name
		st[9] = 4096;
		unsafe { put(out, st) };
		Ok(0)
	}

	fn dupfd(&mut self, fd: usize) -> Result<Fd, isize> {
		Ok(match self.fd(fd)? {
			Fd::Con => Fd::Con,
			&mut Fd::Dev { dev, ino } => Fd::Dev { dev, ino },
			&mut Fd::File { ino, pos, append, r, w, nb } => Fd::File { ino, pos, append, r, w, nb },
			&mut Fd::Dir { ino, pos } => Fd::Dir { ino, pos },
		})
	}
}

