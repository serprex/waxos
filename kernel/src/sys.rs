// The Linux syscalls waxhost makes, answered in ring 0.
// waxhost is a static musl program; its `syscall` instruction jumps to sys_entry at CPL 0.
// sysret would drop to ring 3, so sys_entry returns with popfq & jmp instead.
// It switches to the thread's kernel stack first, as the program may have data under its rsp (the red zone)
use crate::fs::{EEXIST, EINVAL, EISDIR, ENOENT, ENOTDIR, Fs, Node};
use crate::{kprintln, mem, serial, task, time};
use alloc::string::String;
use alloc::vec::Vec;
use core::arch::{asm, global_asm};

global_asm!(
	r#"
.section .text
// The program's registers go on this thread's kernel stack: Regs below, then the rest.
// gs points at this CPU's task::Cpu: its kernel stack top, then a spot for the program's rsp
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
const EBADF: isize = 9;
const ENOMEM: isize = 12;
const EFAULT: isize = 14;
const ENOTTY: isize = 25;
const ECHILD: isize = 10;
const ESPIPE: isize = 29;
const ERANGE: isize = 34;

const AT_FDCWD: isize = -100;

enum Fd {
	Con,
	// /dev/null: reads give nothing, writes are thrown away
	Null,
	File { ino: usize, pos: usize, append: bool, r: bool, w: bool },
	Dir { ino: usize, pos: usize },
}

struct Sys {
	fs: Fs,
	fds: Vec<Option<Fd>>,
	cwd: usize,
	cwd_path: String,
	strace: bool,
	rand: u64,
	warned: [bool; 512],
}

static mut SYS: Option<Sys> = None;

#[allow(static_mut_refs)]
fn sys() -> &'static mut Sys {
	// SAFETY: one CPU & no interrupts. Threads switch only in task.rs, never while this is held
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
			cwd_path: "/".into(),
			strace,
			rand: time::rdtsc() | 1,
			warned: [false; 512],
		});
		wrmsr(MSR_EFER, rdmsr(MSR_EFER) | 1);
		// syscall loads cs 0x08 & ss 0x10, the kernel's
		wrmsr(MSR_STAR, 0x08 << 32);
		wrmsr(MSR_LSTAR, sys_entry as *const () as u64);
		// clear TF, DF & IF on entry: no interrupts in the kernel
		wrmsr(MSR_FMASK, 0x700);
	}
}

pub fn file(path: &str) -> Option<&'static [u8]> {
	let s = sys();
	let ino = s.fs.lookup(0, path).ok()?;
	match s.fs.node(ino) {
		Node::File(b) => Some(b),
		Node::Dir(_) => None,
	}
}

// A C string from the program
unsafe fn cstr<'a>(p: usize) -> Result<&'a str, isize> {
	if p == 0 {
		return Err(EFAULT);
	}
	let s = unsafe { core::ffi::CStr::from_ptr(p as *const core::ffi::c_char) };
	s.to_str().map_err(|_| EINVAL)
}

unsafe fn buf<'a>(p: usize, n: usize) -> &'a mut [u8] {
	if n == 0 { &mut [] } else { unsafe { core::slice::from_raw_parts_mut(p as *mut u8, n) } }
}

unsafe fn put<T>(p: usize, v: T) {
	unsafe { (p as *mut T).write_unaligned(v) };
}

// whether syscalls are logged
pub fn strace() -> bool {
	sys().strace
}

#[unsafe(no_mangle)]
extern "C" fn sys_dispatch(r: &Regs) -> isize {
	let res = match unsafe { task::call(r.nr, r.a, r as *const Regs as *const usize) } {
		Some(res) => res,
		None => {
			// reading the console: let other threads run until a line is typed
			if matches!(r.nr, 0 | 17 | 19) && sys().is_con(r.a[0]) {
				while !unsafe { (*core::ptr::addr_of_mut!(serial::TTY)).poll() } {
					task::yield_now();
				}
			}
			unsafe { sys().call(r.nr, r.a) }
		}
	};
	let v = match res {
		Ok(v) => v as isize,
		Err(e) => -e,
	};
	if strace() {
		kprintln!("[sys {} {:x?} = {}]", r.nr, &r.a, v);
	}
	v
}

impl Sys {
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
	fn base(&mut self, dirfd: usize, path: &str) -> Result<usize, isize> {
		if path.starts_with('/') || dirfd as isize == AT_FDCWD {
			return Ok(self.cwd);
		}
		match self.fd(dirfd)? {
			Fd::Dir { ino, .. } => Ok(*ino),
			_ => Err(ENOTDIR),
		}
	}

	// a file fd's inode, position & whether it reads or writes; Ok(None) for the console.
	// /dev/null gives inode usize::MAX
	fn filefd(&mut self, fd: usize) -> Result<Option<(usize, usize, bool, bool, bool)>, isize> {
		match self.fd(fd)? {
			Fd::Con => Ok(None),
			Fd::Null => Ok(Some((usize::MAX, 0, false, true, true))),
			Fd::Dir { .. } => Err(EISDIR),
			&mut Fd::File { ino, pos, append, r, w } => Ok(Some((ino, pos, append, r, w))),
		}
	}

	fn setpos(&mut self, fd: usize, to: usize) {
		if let Ok(Fd::File { pos, .. }) = self.fd(fd) {
			*pos = to;
		}
	}

	fn read(&mut self, fd: usize, b: &mut [u8], at: Option<usize>) -> Result<usize, isize> {
		let Some((ino, pos, _, r, _)) = self.filefd(fd)? else {
			return Ok(unsafe { (*core::ptr::addr_of_mut!(serial::TTY)).read(b) });
		};
		if !r {
			return Err(EBADF);
		}
		if ino == usize::MAX {
			return Ok(0);
		}
		let p = at.unwrap_or(pos);
		let Node::File(data) = self.fs.node(ino) else { return Err(EISDIR) };
		let n = b.len().min(data.len().saturating_sub(p));
		b[..n].copy_from_slice(&data[p..p + n]);
		if at.is_none() {
			self.setpos(fd, p + n);
		}
		Ok(n)
	}

	fn write(&mut self, fd: usize, b: &[u8], at: Option<usize>) -> Result<usize, isize> {
		let Some((ino, pos, append, _, w)) = self.filefd(fd)? else {
			serial::write(b);
			return Ok(b.len());
		};
		if !w {
			return Err(EBADF);
		}
		if ino == usize::MAX {
			return Ok(b.len());
		}
		let Node::File(data) = self.fs.node(ino) else { return Err(EISDIR) };
		let p = if append { data.len() } else { at.unwrap_or(pos) };
		if data.len() < p + b.len() {
			data.resize(p + b.len(), 0);
		}
		data[p..p + b.len()].copy_from_slice(b);
		if at.is_none() {
			self.setpos(fd, p + b.len());
		}
		Ok(b.len())
	}

	fn open(&mut self, dirfd: usize, path: &str, flags: usize) -> Result<usize, isize> {
		const O_CREAT: usize = 0x40;
		const O_EXCL: usize = 0x80;
		const O_TRUNC: usize = 0x200;
		const O_APPEND: usize = 0x400;
		const O_DIRECTORY: usize = 0x10000;
		if path == "/dev/tty" || path == "/dev/stdin" || path == "/dev/stdout" || path == "/dev/stderr" {
			return Ok(self.newfd(Fd::Con, 0));
		}
		if path == "/dev/null" {
			return Ok(self.newfd(Fd::Null, 0));
		}
		let base = self.base(dirfd, path)?;
		let ino = match self.fs.lookup(base, path) {
			Ok(_) if flags & O_CREAT != 0 && flags & O_EXCL != 0 => return Err(EEXIST),
			Ok(i) => i,
			Err(ENOENT) if flags & O_CREAT != 0 => self.fs.create(base, path, false)?,
			Err(e) => return Err(e),
		};
		let acc = flags & 3;
		let f = match self.fs.node(ino) {
			Node::Dir(_) if acc != 0 => return Err(EISDIR),
			Node::Dir(_) => Fd::Dir { ino, pos: 0 },
			Node::File(_) if flags & O_DIRECTORY != 0 => return Err(ENOTDIR),
			Node::File(data) => {
				if flags & O_TRUNC != 0 && acc != 0 {
					data.clear();
				}
				Fd::File { ino, pos: 0, append: flags & O_APPEND != 0, r: acc != 1, w: acc != 0 }
			}
		};
		Ok(self.newfd(f, 0))
	}

	// struct stat, 144 bytes
	fn stat(&mut self, f: Option<usize>, out: usize) -> Result<usize, isize> {
		let (ino, mode, size) = match f {
			None => (0, 0o20620, 0),
			Some(ino) => match self.fs.node(ino) {
				Node::Dir(_) => (ino, 0o40755, 4096),
				Node::File(d) => (ino, 0o100755, d.len()),
			},
		};
		let t = (time::unix_ns() / 1_000_000_000) as u64;
		let mut st = [0u64; 18];
		st[1] = ino as u64 + 1; // st_ino
		st[2] = 1; // st_nlink
		st[3] = mode; // st_mode, & st_uid 0 above it
		st[6] = size as u64; // st_size
		st[7] = 4096; // st_blksize
		st[8] = (size as u64).div_ceil(512); // st_blocks
		st[9] = t;
		st[11] = t;
		st[13] = t;
		unsafe { put(out, st) };
		Ok(0)
	}

	fn fdstat(&mut self, fd: usize, out: usize) -> Result<usize, isize> {
		let ino = match self.fd(fd)? {
			Fd::Con | Fd::Null => None,
			Fd::File { ino, .. } | Fd::Dir { ino, .. } => Some(*ino),
		};
		self.stat(ino, out)
	}

	fn getdents(&mut self, fd: usize, out: &mut [u8]) -> Result<usize, isize> {
		let Fd::Dir { ino, pos } = *self.fd(fd)? else { return Err(ENOTDIR) };
		let Node::Dir(d) = self.fs.node(ino) else { return Err(ENOTDIR) };
		let names = [(".", ino), ("..", 0)].into_iter().chain(d.iter().map(|(k, v)| (k.as_str(), *v)));
		let mut at = 0;
		let mut done = 0;
		let entries: Vec<(String, usize)> = names.skip(pos).map(|(n, i)| (n.into(), i)).collect();
		for (name, i) in entries {
			let len = (19 + name.len() + 1).div_ceil(8) * 8;
			if at + len > out.len() {
				break;
			}
			let ty = match self.fs.node(i) {
				Node::Dir(_) => 4,
				Node::File(_) => 8,
			};
			let e = &mut out[at..at + len];
			e.fill(0);
			e[..8].copy_from_slice(&(i as u64 + 1).to_le_bytes());
			e[8..16].copy_from_slice(&((pos + done + 1) as u64).to_le_bytes());
			e[16..18].copy_from_slice(&(len as u16).to_le_bytes());
			e[18] = ty;
			e[19..19 + name.len()].copy_from_slice(name.as_bytes());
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
		const MAP_FIXED: usize = 0x10;
		const MAP_ANON: usize = 0x20;
		const MAP_FIXED_NOREPLACE: usize = 0x100000;
		let len = mem::round(len);
		let at = if flags & (MAP_FIXED | MAP_FIXED_NOREPLACE) != 0 {
			// over memory the program already has, as fresh pages
			unsafe { core::ptr::write_bytes(addr as *mut u8, 0, len) };
			addr
		} else {
			mem::alloc(len).ok_or(ENOMEM)?
		};
		if flags & MAP_ANON == 0 {
			// a file is copied in; changes aren't written back
			let mut b = alloc::vec![0u8; len];
			let n = self.read(fd, &mut b, Some(off)).inspect_err(|_| mem::free(at, at + len))?;
			unsafe { core::ptr::copy_nonoverlapping(b.as_ptr(), at as *mut u8, n) };
		}
		Ok(at)
	}

	fn path_of(&self, path: &str) -> String {
		let mut parts: Vec<&str> = Vec::new();
		let joined;
		let full = if path.starts_with('/') {
			path
		} else {
			joined = alloc::format!("{}/{}", self.cwd_path, path);
			&joined
		};
		for p in full.split('/') {
			match p {
				"" | "." => {}
				".." => {
					parts.pop();
				}
				p => parts.push(p),
			}
		}
		let mut s = String::new();
		for p in parts {
			s.push('/');
			s.push_str(p);
		}
		if s.is_empty() {
			s.push('/');
		}
		s
	}

	unsafe fn call(&mut self, nr: usize, a: [usize; 6]) -> Result<usize, isize> {
		unsafe {
			match nr {
				0 => self.read(a[0], buf(a[1], a[2]), None),
				1 => self.write(a[0], buf(a[1], a[2]), None),
				2 => self.open(AT_FDCWD as usize, cstr(a[0])?, a[1]),
				257 => self.open(a[0], cstr(a[1])?, a[2]),
				3 => {
					self.fd(a[0])?;
					self.fds[a[0]] = None;
					Ok(0)
				}
				4 | 6 => {
					let p = cstr(a[0])?;
					let ino = self.fs.lookup(self.cwd, p)?;
					self.stat(Some(ino), a[1])
				}
				5 => self.fdstat(a[0], a[1]),
				// newfstatat; AT_EMPTY_PATH is fstat
				262 => {
					let p = cstr(a[1])?;
					if p.is_empty() && a[3] & 0x1000 != 0 {
						return self.fdstat(a[0], a[2]);
					}
					let base = self.base(a[0], p)?;
					let ino = self.fs.lookup(base, p)?;
					self.stat(Some(ino), a[2])
				}
				8 => {
					let (off, whence) = (a[1] as isize, a[2]);
					let fs = &mut self.fs;
					let f = self.fds.get_mut(a[0]).and_then(|f| f.as_mut()).ok_or(EBADF)?;
					let Fd::File { ino, pos, .. } = f else { return Err(ESPIPE) };
					let end = match fs.node(*ino) {
						Node::File(d) => d.len(),
						Node::Dir(_) => 0,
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
				10 => Ok(0),
				11 => {
					mem::free(a[0], a[0] + a[1]);
					Ok(0)
				}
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
				16 => {
					if !matches!(self.fd(a[0])?, Fd::Con) {
						return Err(ENOTTY);
					}
					match a[1] {
						// TCGETS: a terminal, so isatty is true
						0x5401 => {
							put(a[2], [0u8; 60]);
							Ok(0)
						}
						0x5402..=0x5404 => Ok(0),
						// TIOCGWINSZ
						0x5413 => {
							put(a[2], [24u16, 80, 0, 0]);
							Ok(0)
						}
						_ => Err(ENOTTY),
					}
				}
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
					// poll: nothing is ever pending, the standard files are open
					for i in 0..a[1] {
						put(a[0] + i * 8 + 6, 0u16);
					}
					Ok(0)
				}
				// mremap: musl then copies
				25 => Err(ENOSYS),
				28 => {
					// MADV_DONTNEED gives zero pages
					if a[2] == 4 {
						core::ptr::write_bytes(a[0] as *mut u8, 0, a[1]);
					}
					Ok(0)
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
					self.fds[a[1]] = Some(f);
					Ok(a[1])
				}
				39 => Ok(1),
				110 => Ok(0),
				231 => crate::exit(a[0] as i32),
				// kill, tkill, tgkill: there's only us, so a signal ends us, as abort() does.
				// Without this abort() goes on to hlt, which in ring 0 stops the CPU for good
				62 | 200 | 234 => {
					let sig = if nr == 234 { a[2] } else { a[1] };
					if sig == 0 {
						return Ok(0);
					}
					kprintln!("waxos: killed by signal {sig}");
					crate::exit(128 + sig as i32)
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
					1 | 2 | 4 => self.fd(a[0]).map(|_| 0),
					3 => self.fd(a[0]).map(|f| if matches!(f, Fd::Dir { .. }) { 0o200000 } else { 2 }),
					_ => Err(EINVAL),
				},
				74 | 75 => Ok(0),
				77 => {
					let Fd::File { ino, .. } = *self.fd(a[0])? else { return Err(EINVAL) };
					if let Node::File(d) = self.fs.node(ino) {
						d.resize(a[1], 0);
					}
					Ok(0)
				}
				79 => {
					let p = self.cwd_path.as_bytes();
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
					if let Node::File(_) = self.fs.node(ino) {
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
				83 => self.fs.create(self.cwd, cstr(a[0])?, true).map(|_| 0),
				258 => {
					let p = cstr(a[1])?;
					let base = self.base(a[0], p)?;
					self.fs.create(base, p, true).map(|_| 0)
				}
				84 => self.fs.remove(self.cwd, cstr(a[0])?, true).map(|_| 0),
				87 => self.fs.remove(self.cwd, cstr(a[0])?, false).map(|_| 0),
				263 => {
					let p = cstr(a[1])?;
					let base = self.base(a[0], p)?;
					self.fs.remove(base, p, a[2] & 0x200 != 0).map(|_| 0)
				}
				89 | 267 => Err(EINVAL),
				96 => {
					let ns = time::unix_ns();
					put(a[0], [ns / 1_000_000_000, ns % 1_000_000_000 / 1000]);
					Ok(0)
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
				102 | 104 | 107 | 108 => Ok(0),
				131 => {
					if a[1] != 0 {
						put(a[1], [0u64, 2, 0]);
					}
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
				217 => self.getdents(a[0], buf(a[1], a[2])),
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

	fn dupfd(&mut self, fd: usize) -> Result<Fd, isize> {
		Ok(match self.fd(fd)? {
			Fd::Con => Fd::Con,
			Fd::Null => Fd::Null,
			&mut Fd::File { ino, pos, append, r, w } => Fd::File { ino, pos, append, r, w },
			&mut Fd::Dir { ino, pos } => Fd::Dir { ino, pos },
		})
	}
}

