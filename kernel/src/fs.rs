// A file system in memory, filled from a ustar archive (QEMU's -initrd) at boot.
// Files can be made, written, renamed & removed; nothing is saved
use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;

pub enum Node {
	File(Vec<u8>),
	Dir(BTreeMap<String, usize>),
}

pub struct Fs {
	// by inode number; a removed one is None. 0 is the root
	pub nodes: Vec<Option<Node>>,
}

pub const ENOENT: isize = 2;
pub const EEXIST: isize = 17;
pub const ENOTDIR: isize = 20;
pub const EISDIR: isize = 21;
pub const ENOTEMPTY: isize = 39;
pub const EINVAL: isize = 22;

impl Fs {
	pub fn new() -> Fs {
		Fs { nodes: alloc::vec![Some(Node::Dir(BTreeMap::new()))] }
	}

	pub fn node(&mut self, ino: usize) -> &mut Node {
		self.nodes[ino].as_mut().unwrap()
	}

	fn dir(&mut self, ino: usize) -> Result<&mut BTreeMap<String, usize>, isize> {
		match self.node(ino) {
			Node::Dir(d) => Ok(d),
			Node::File(_) => Err(ENOTDIR),
		}
	}

	// The parent directory & last name of a path from cwd. "/" gives (0, "")
	pub fn parent<'p>(&mut self, cwd: usize, path: &'p str) -> Result<(usize, &'p str), isize> {
		let path = path.trim_end_matches('/');
		let (dir, name) = match path.rfind('/') {
			Some(i) => (&path[..i], &path[i + 1..]),
			None => ("", path),
		};
		let start = if path.starts_with('/') { 0 } else { cwd };
		let ino = if dir.is_empty() { start } else { self.walk(start, dir)? };
		self.dir(ino)?;
		Ok((ino, name))
	}

	fn walk(&mut self, mut ino: usize, path: &str) -> Result<usize, isize> {
		// a stack of the directories walked, for ".."
		let mut up = Vec::new();
		if path.starts_with('/') {
			ino = 0;
		}
		for part in path.split('/') {
			match part {
				"" | "." => {}
				".." => ino = up.pop().unwrap_or(0),
				_ => {
					let next = *self.dir(ino)?.get(part).ok_or(ENOENT)?;
					up.push(ino);
					ino = next;
				}
			}
		}
		Ok(ino)
	}

	pub fn lookup(&mut self, cwd: usize, path: &str) -> Result<usize, isize> {
		if path.is_empty() {
			return Err(ENOENT);
		}
		self.walk(cwd, path)
	}

	fn add(&mut self, n: Node) -> usize {
		self.nodes.push(Some(n));
		self.nodes.len() - 1
	}

	// A new file or directory at path, which must not be there
	pub fn create(&mut self, cwd: usize, path: &str, dir: bool) -> Result<usize, isize> {
		let (p, name) = self.parent(cwd, path)?;
		if name.is_empty() || name == "." || name == ".." || self.dir(p)?.contains_key(name) {
			return Err(EEXIST);
		}
		let ino = self.add(if dir { Node::Dir(BTreeMap::new()) } else { Node::File(Vec::new()) });
		self.dir(p)?.insert(name.into(), ino);
		Ok(ino)
	}

	pub fn remove(&mut self, cwd: usize, path: &str, dir: bool) -> Result<(), isize> {
		let (p, name) = self.parent(cwd, path)?;
		let ino = *self.dir(p)?.get(name).ok_or(ENOENT)?;
		match (self.node(ino), dir) {
			(Node::Dir(d), true) if !d.is_empty() => return Err(ENOTEMPTY),
			(Node::Dir(_), false) => return Err(EISDIR),
			(Node::File(_), true) => return Err(ENOTDIR),
			_ => {}
		}
		self.dir(p)?.remove(name);
		self.nodes[ino] = None;
		Ok(())
	}

	pub fn rename(&mut self, cwd: usize, from: &str, to: &str) -> Result<(), isize> {
		let (fp, fname) = self.parent(cwd, from)?;
		let ino = *self.dir(fp)?.get(fname).ok_or(ENOENT)?;
		let (tp, tname) = self.parent(cwd, to)?;
		if tname.is_empty() {
			return Err(EINVAL);
		}
		if let Some(&old) = self.dir(tp)?.get(tname) {
			if let Node::Dir(_) = self.node(old) {
				return Err(EISDIR);
			}
			self.nodes[old] = None;
		}
		self.dir(fp)?.remove(fname);
		self.dir(tp)?.insert(tname.into(), ino);
		Ok(())
	}

	// Makes path's directories, & the file with data at its end
	fn put(&mut self, path: &str, data: Option<&[u8]>) {
		let mut ino = 0;
		let parts: Vec<&str> = path.split('/').filter(|p| !p.is_empty() && *p != ".").collect();
		for (i, part) in parts.iter().enumerate() {
			let last = i == parts.len() - 1;
			let Ok(d) = self.dir(ino) else { return };
			ino = match d.get(*part) {
				Some(&n) => n,
				None => {
					let n = match (last, data) {
						(true, Some(b)) => self.add(Node::File(b.to_vec())),
						_ => self.add(Node::Dir(BTreeMap::new())),
					};
					self.dir(ino).unwrap().insert((*part).into(), n);
					n
				}
			};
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
				core::str::from_utf8(&f[..e]).unwrap_or("")
			};
			let size = usize::from_str_radix(field(124, 12).trim(), 8).unwrap_or(0);
			let mut name = String::new();
			if &h[257..262] == b"ustar" && !field(345, 155).is_empty() {
				name.push_str(field(345, 155));
				name.push('/');
			}
			name.push_str(field(0, 100));
			let data = &tar[at + 512..(at + 512 + size).min(tar.len())];
			match h[156] {
				b'0' | 0 => self.put(&name, Some(data)),
				b'5' => self.put(&name, None),
				_ => {}
			}
			at += 512 + size.div_ceil(512) * 512;
		}
	}
}
