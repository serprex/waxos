// A file system in memory, filled from a ustar archive (QEMU's -initrd) at boot.
// Files can be made, written, renamed, linked & removed; nothing is saved.
// Names are bytes, any but / & 0. Each inode has a mode, owner, link count & times, as POSIX wants
use crate::data::Data;
use crate::mem;
use alloc::collections::BTreeMap;
use alloc::vec::Vec;

pub enum Node {
	File(Data),
	Dir(BTreeMap<Vec<u8>, usize>),
	// a symbolic link & the path it holds
	Link(Vec<u8>),
	// a named pipe
	Fifo(Fifo),
	// a character device, as in /dev
	Dev(Dev),
}

// how much a fifo holds before its writer waits
pub const FIFO_SIZE: usize = 64 << 10;

#[derive(Default)]
pub struct Fifo {
	// what's been written & not read yet
	pub buf: Vec<u8>,
	// how many times it's been opened to read & to write, so an open that waits
	// for the other end sees one that came & went
	pub opens: [usize; 2],
}

#[derive(Clone, Copy)]
pub enum Dev {
	// reads give nothing, writes are thrown away
	Null,
	// reads give zero bytes, writes are thrown away
	Zero,
	// reads give zero bytes, writes fail as if the disk is full
	Full,
	// reads give random bytes, writes are thrown away
	Random,
	// the console
	Tty,
}

// The names in path, less any "."
fn parts(path: &[u8]) -> Vec<&[u8]> {
	path.split(|&c| c == b'/').filter(|p| !p.is_empty() && *p != b".").collect()
}

impl Dev {
	// the device number stat gives, as Linux has them
	pub fn rdev(self) -> u64 {
		match self {
			Dev::Null => 0x103,
			Dev::Zero => 0x105,
			Dev::Full => 0x107,
			Dev::Random => 0x108,
			Dev::Tty => 0x500,
		}
	}

	pub fn from_rdev(n: u64) -> Option<Dev> {
		[Dev::Null, Dev::Zero, Dev::Full, Dev::Random, Dev::Tty].into_iter().find(|d| d.rdev() == n)
	}
}

pub struct Inode {
	pub node: Node,
	// the permission bits, with set-uid, set-gid & sticky
	pub mode: u32,
	pub uid: u32,
	pub gid: u32,
	// names it has, 0 once removed; dirs count theirs when stat asks
	pub nlink: u32,
	// times in ns since 1970
	pub atime: u64,
	pub mtime: u64,
	pub ctime: u64,
	// a dir's parent, for ".."
	pub parent: usize,
}

pub struct Fs {
	// by inode number; a free one is None. 0 is the root
	pub nodes: Vec<Option<Inode>>,
	// how many of those are None
	free: usize,
	// those with no names left, oldest first. sweep frees them when they're not in use
	gone: Vec<usize>,
}

pub const EPERM: isize = 1;
pub const ENOENT: isize = 2;
pub const EBUSY: isize = 16;
pub const EEXIST: isize = 17;
pub const ENOTDIR: isize = 20;
pub const EISDIR: isize = 21;
pub const EINVAL: isize = 22;
pub const EFBIG: isize = 27;
pub const ENOSPC: isize = 28;
pub const ENOTEMPTY: isize = 39;
pub const ELOOP: isize = 40;

// how many inodes there can be
pub const MAX_INODES: usize = 1 << 16;

// the S_IF bits stat gives for each kind
pub const S_IFIFO: u32 = 0o010000;
pub const S_IFCHR: u32 = 0o020000;
pub const S_IFDIR: u32 = 0o040000;
pub const S_IFREG: u32 = 0o100000;
pub const S_IFLNK: u32 = 0o120000;

pub fn now() -> u64 {
	crate::time::unix_ns() as u64
}

impl Inode {
	pub fn new(node: Node, mode: u32) -> Inode {
		let t = now();
		Inode { node, mode: mode & 0o7777, uid: 0, gid: 0, nlink: 1, atime: t, mtime: t, ctime: t, parent: 0 }
	}

	pub fn kind(&self) -> u32 {
		match self.node {
			Node::File(_) => S_IFREG,
			Node::Dir(_) => S_IFDIR,
			Node::Link(_) => S_IFLNK,
			Node::Fifo(_) => S_IFIFO,
			Node::Dev(_) => S_IFCHR,
		}
	}
}

impl Fs {
	pub fn new() -> Fs {
		Fs { nodes: alloc::vec![Some(Inode::new(Node::Dir(BTreeMap::new()), 0o755))], free: 0, gone: Vec::new() }
	}

	pub fn inode(&mut self, ino: usize) -> &mut Inode {
		self.nodes[ino].as_mut().unwrap()
	}

	pub fn node(&mut self, ino: usize) -> &mut Node {
		&mut self.inode(ino).node
	}

	fn dir(&mut self, ino: usize) -> Result<&mut BTreeMap<Vec<u8>, usize>, isize> {
		match self.node(ino) {
			Node::Dir(d) => Ok(d),
			_ => Err(ENOTDIR),
		}
	}

	// marks a dir's names as changed
	fn touch_dir(&mut self, ino: usize) {
		let t = now();
		let i = self.inode(ino);
		i.mtime = t;
		i.ctime = t;
	}

	// The parent directory & last name of a path from cwd. "/" gives (0, "")
	pub fn parent<'p>(&mut self, cwd: usize, path: &'p [u8]) -> Result<(usize, &'p [u8]), isize> {
		let path = &path[..path.iter().rposition(|&c| c != b'/').map_or(0, |i| i + 1)];
		let (dir, name) = match path.iter().rposition(|&c| c == b'/') {
			Some(i) => (&path[..i], &path[i + 1..]),
			None => (&path[..0], path),
		};
		let start = if path.starts_with(b"/") { 0 } else { cwd };
		let ino = if dir.is_empty() { start } else { self.walk(start, dir, true, 0)? };
		self.dir(ino)?;
		// nothing can be made in a removed dir
		if self.inode(ino).nlink == 0 {
			return Err(ENOENT);
		}
		Ok((ino, name))
	}

	// Follows path from dir ino. Symlinks on the way are followed, & the last one too with follow
	// or a / at the end
	fn walk(&mut self, mut ino: usize, path: &[u8], follow: bool, depth: u32) -> Result<usize, isize> {
		if path.starts_with(b"/") {
			ino = 0;
		}
		let follow = follow || path.ends_with(b"/");
		let parts = parts(path);
		for (i, part) in parts.iter().enumerate() {
			if *part == b".." {
				self.dir(ino)?;
				ino = self.inode(ino).parent;
				continue;
			}
			let next = *self.dir(ino)?.get(*part).ok_or(ENOENT)?;
			if let Node::Link(t) = self.node(next) {
				if follow || i + 1 < parts.len() {
					if depth >= 40 {
						return Err(ELOOP);
					}
					let t = t.clone();
					ino = self.walk(ino, &t, true, depth + 1)?;
					continue;
				}
			}
			ino = next;
		}
		if path.ends_with(b"/") {
			self.dir(ino)?;
		}
		Ok(ino)
	}

	// The inode at path, following symlinks
	pub fn lookup(&mut self, cwd: usize, path: &[u8]) -> Result<usize, isize> {
		self.lookup_at(cwd, path, true)
	}

	// The same, but a symlink at the end is given itself when follow is false
	pub fn lookup_at(&mut self, cwd: usize, path: &[u8], follow: bool) -> Result<usize, isize> {
		if path.is_empty() {
			return Err(ENOENT);
		}
		self.walk(cwd, path, follow, 0)
	}

	// How many inodes there are
	pub fn count(&self) -> usize {
		self.nodes.len() - self.free
	}

	fn add(&mut self, n: Inode) -> usize {
		// a free number is used again
		if self.free > 0 {
			let i = self.nodes.iter().position(Option::is_none).unwrap();
			self.nodes[i] = Some(n);
			self.free -= 1;
			return i;
		}
		self.nodes.push(Some(n));
		self.nodes.len() - 1
	}

	// A new node at path, which must not be there, with the permission bits in mode
	pub fn make(&mut self, cwd: usize, path: &[u8], node: Node, mode: u32) -> Result<usize, isize> {
		let (p, name) = self.parent(cwd, path)?;
		if name.is_empty() || name == b"." || name == b".." || self.dir(p)?.contains_key(name) {
			return Err(EEXIST);
		}
		if mem::heap_tight() || self.count() >= MAX_INODES {
			return Err(ENOSPC);
		}
		let mut i = Inode::new(node, mode);
		i.parent = p;
		let ino = self.add(i);
		self.dir(p)?.insert(name.into(), ino);
		self.touch_dir(p);
		Ok(ino)
	}

	pub fn create(&mut self, cwd: usize, path: &[u8], dir: bool, mode: u32) -> Result<usize, isize> {
		let n = if dir { Node::Dir(BTreeMap::new()) } else { Node::File(Data::default()) };
		self.make(cwd, path, n, mode)
	}

	// One name less for ino: with none left it goes when it's not in use
	fn unlink_ino(&mut self, ino: usize) {
		let i = self.inode(ino);
		i.nlink = i.nlink.saturating_sub(1);
		i.ctime = now();
		if i.nlink == 0 {
			self.gone.push(ino);
		}
	}

	// Frees the inodes with no names that used says aren't open
	pub fn sweep(&mut self, used: impl Fn(usize) -> bool) {
		if self.gone.is_empty() {
			return;
		}
		let mut kept: Vec<usize> = Vec::new();
		for ino in core::mem::take(&mut self.gone) {
			// a dir in use needs its parent for "..". Dirs are removed before their parents
			if used(ino) || kept.iter().any(|&k| self.inode(k).parent == ino) {
				kept.push(ino);
			} else {
				self.nodes[ino] = None;
				self.free += 1;
			}
		}
		self.gone = kept;
	}

	pub fn remove(&mut self, cwd: usize, path: &[u8], dir: bool) -> Result<(), isize> {
		let (p, name) = self.parent(cwd, path)?;
		if name.is_empty() {
			return Err(EBUSY);
		}
		if name == b"." || name == b".." {
			return Err(EINVAL);
		}
		let ino = *self.dir(p)?.get(name).ok_or(ENOENT)?;
		match (self.node(ino), dir) {
			(Node::Dir(d), true) if !d.is_empty() => return Err(ENOTEMPTY),
			(Node::Dir(_), false) => return Err(EISDIR),
			(Node::Dir(_), true) => {}
			(_, true) => return Err(ENOTDIR),
			_ => {}
		}
		self.dir(p)?.remove(name);
		self.touch_dir(p);
		self.unlink_ino(ino);
		Ok(())
	}

	// A new name to for what's at from. A symlink at from is linked itself unless follow
	pub fn link(&mut self, cwd: usize, from: &[u8], to: &[u8], follow: bool) -> Result<(), isize> {
		let ino = self.lookup_at(cwd, from, follow)?;
		if let Node::Dir(_) = self.node(ino) {
			return Err(EPERM);
		}
		let (p, name) = self.parent(cwd, to)?;
		if name.is_empty() || name == b"." || name == b".." || self.dir(p)?.contains_key(name) {
			return Err(EEXIST);
		}
		if mem::heap_tight() {
			return Err(ENOSPC);
		}
		self.dir(p)?.insert(name.into(), ino);
		self.touch_dir(p);
		let i = self.inode(ino);
		i.nlink += 1;
		i.ctime = now();
		Ok(())
	}

	pub fn rename(&mut self, cwd: usize, from: &[u8], to: &[u8]) -> Result<(), isize> {
		let (fp, fname) = self.parent(cwd, from)?;
		if fname.is_empty() || fname == b"." || fname == b".." {
			return Err(EINVAL);
		}
		let ino = *self.dir(fp)?.get(fname).ok_or(ENOENT)?;
		let (tp, tname) = self.parent(cwd, to)?;
		if tname.is_empty() || tname == b"." || tname == b".." {
			return Err(EINVAL);
		}
		let isdir = matches!(self.node(ino), Node::Dir(_));
		if isdir {
			// a dir can't go inside itself
			let mut d = tp;
			loop {
				if d == ino {
					return Err(EINVAL);
				}
				if d == 0 {
					break;
				}
				d = self.inode(d).parent;
			}
		}
		if let Some(&old) = self.dir(tp)?.get(tname) {
			if old == ino {
				return Ok(());
			}
			match (self.node(old), isdir) {
				(Node::Dir(d), true) if !d.is_empty() => return Err(ENOTEMPTY),
				(Node::Dir(_), false) => return Err(EISDIR),
				(Node::Dir(_), true) => {}
				(_, true) => return Err(ENOTDIR),
				_ => {}
			}
			self.unlink_ino(old);
		}
		self.dir(fp)?.remove(fname);
		self.dir(tp)?.insert(tname.into(), ino);
		self.touch_dir(fp);
		self.touch_dir(tp);
		let i = self.inode(ino);
		i.ctime = now();
		if isdir {
			i.parent = tp;
		}
		Ok(())
	}

	// Makes path's directories, & the node at its end, with the mode & time from the archive.
	// Gives the inode at the end
	fn put(&mut self, path: &[u8], node: Option<Node>, mode: u32, mtime: u64) -> Option<usize> {
		let mut ino = 0;
		let parts = parts(path);
		let mut node = node;
		for (i, part) in parts.iter().enumerate() {
			let last = i == parts.len() - 1;
			let d = self.dir(ino).ok()?;
			ino = match d.get(*part) {
				Some(&n) => n,
				None => {
					let n = match node.take() {
						Some(n) if last => n,
						n => {
							node = n;
							Node::Dir(BTreeMap::new())
						}
					};
					let mut i = Inode::new(n, 0o755);
					i.parent = ino;
					let n = self.add(i);
					self.dir(ino).unwrap().insert((*part).into(), n);
					n
				}
			};
		}
		let i = self.inode(ino);
		i.mode = mode & 0o7777;
		i.atime = mtime;
		i.mtime = mtime;
		i.ctime = mtime;
		Some(ino)
	}

	// Makes the devices in /dev that aren't there yet
	pub fn add_devs(&mut self) {
		let t = now();
		for (name, d) in [("null", Dev::Null), ("zero", Dev::Zero), ("full", Dev::Full), ("random", Dev::Random), ("urandom", Dev::Random), ("tty", Dev::Tty)] {
			let path = alloc::format!("dev/{name}").into_bytes();
			if self.lookup(0, &path).is_err() {
				self.put(&path, Some(Node::Dev(d)), 0o666, t);
			}
		}
	}

	// Fills the file system from a ustar archive
	pub fn load_tar(&mut self, tar: &[u8]) {
		let mut at = 0;
		while at + 512 <= tar.len() {
			let h = &tar[at..at + 512];
			if h[0] == 0 {
				break;
			}
			let field = |a: usize, n: usize| {
				let f = &h[a..a + n];
				let e = f.iter().position(|&c| c == 0).unwrap_or(n);
				&f[..e]
			};
			let oct = |a: usize, n: usize| u64::from_str_radix(core::str::from_utf8(field(a, n)).unwrap_or("").trim(), 8).unwrap_or(0);
			let size = oct(124, 12) as usize;
			let mode = oct(100, 8) as u32;
			let mtime = oct(136, 12) * 1_000_000_000;
			let mut name = Vec::new();
			if &h[257..262] == b"ustar" && !field(345, 155).is_empty() {
				name.extend_from_slice(field(345, 155));
				name.push(b'/');
			}
			name.extend_from_slice(field(0, 100));
			let data = &tar[at + 512..(at + 512 + size).min(tar.len())];
			// owners aren't kept: waxos has one user, root
			match h[156] {
				b'0' | 0 => {
					let mut d = Data::default();
					if d.write(0, data).unwrap_or(0) < data.len() {
						crate::kprintln!("waxos: no memory for /{}", name.escape_ascii());
					}
					self.put(&name, Some(Node::File(d)), mode, mtime)
				}
				b'5' => self.put(&name, None, mode, mtime),
				b'2' => self.put(&name, Some(Node::Link(field(157, 100).into())), 0o777, mtime),
				b'6' => self.put(&name, Some(Node::Fifo(Fifo::default())), mode, mtime),
				b'1' => {
					let _ = self.link(0, field(157, 100), &name, false);
					None
				}
				_ => None,
			};
			at += 512 + size.div_ceil(512) * 512;
		}
	}
}
