// A file system in memory, as kernel/src/fs.rs has it. Filled from a ustar archive; nothing is saved.
// Names & paths are strings with one char for each byte. Errors are thrown as WASI errno numbers

export const EACCES = 2;
export const EAGAIN = 6;
export const EBADF = 8;
export const EBUSY = 10;
export const ECHILD = 12;
export const EDEADLK = 16;
export const EEXIST = 20;
export const EFAULT = 21;
export const EFBIG = 22;
export const EINTR = 27;
export const EINVAL = 28;
export const EIO = 29;
export const EISDIR = 31;
export const ELOOP = 32;
export const ENOENT = 44;
export const ENOSPC = 51;
export const ENOTDIR = 54;
export const ENOTEMPTY = 55;
export const ENOTSUP = 58;
export const ENXIO = 60;
export const EPERM = 63;
export const EPIPE = 64;
export const ERANGE = 68;
export const ENOTTY = 59;
export const ESPIPE = 70;
export const ESRCH = 71;

// the most bytes a file can have, as in the kernel
const MAXFILE = 2 ** 32;

// the S_IF bits stat gives for each kind
export const FIFO = 0o010000;
export const CHR = 0o020000;
export const DIR = 0o040000;
export const REG = 0o100000;
export const LNK = 0o120000;

// device numbers, as Linux has them
export const DEV = { null: 0x103, zero: 0x105, full: 0x107, random: 0x108, tty: 0x500 };

// ms as ns, to the microsecond
export const ns = (ms) => BigInt(Math.round(ms * 1000)) * 1000n;

// ns since 1970
export const now = () => ns(performance.timeOrigin + performance.now());

// Fills b with random bytes. 64K is the most getRandomValues gives at once
export function random(b) {
	for (let k = 0; k < b.length; k += 65536) crypto.getRandomValues(b.subarray(k, k + 65536));
	return b;
}

// a pipe, or what a fifo holds. wait has the processes waiting on it, opens counts how often
// each end was opened
export function newPipe() {
	return { bufs: [], size: 0, readers: 0, writers: 0, ropens: 0, wopens: 0, wait: new Set() };
}

// the bytes of a string with one char for each
export function bytes(s) {
	const b = new Uint8Array(s.length);
	for (let i = 0; i < s.length; i++) b[i] = s.charCodeAt(i);
	return b;
}

export function text(b) {
	let s = '';
	for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode.apply(null, b.subarray(i, i + 8192));
	return s;
}

export class Fs {
	constructor() {
		this.nino = 1;
		this.root = this.inode(DIR, 0o755);
		this.root.parent = this.root;
	}

	// val is what it holds: a dir's names, a link's target, a fifo's pipe or a device's number
	inode(kind, mode, val) {
		const t = now();
		const i = { ino: this.nino++, kind, mode: mode & 0o7777, uid: 0, gid: 0, nlink: 1, atime: t, mtime: t, ctime: t, parent: null, val };
		if (kind === DIR) i.val = new Map();
		else if (kind === FIFO) i.val = newPipe();
		else if (kind === REG) {
			// buf may be longer than the file, so it can grow in place
			i.buf = val ?? new Uint8Array(0);
			i.size = i.buf.length;
			// the compiled module, if it was run since it last changed
			i.module = null;
		}
		return i;
	}

	dir(i) {
		if (i.kind !== DIR) throw ENOTDIR;
		return i.val;
	}

	touchDir(i) {
		i.mtime = i.ctime = now();
	}

	// The parent dir & last name of a path. "/" gives the root & ""
	parent(path) {
		path = path.replace(/\/+$/, '');
		const n = path.lastIndexOf('/');
		const d = n > 0 ? this.walk(this.root, path.slice(0, n), true, 0) : this.root;
		this.dir(d);
		// nothing can be made in a removed dir
		if (d.nlink === 0) throw ENOENT;
		return [d, path.slice(n + 1)];
	}

	// Follows path from dir i. Symlinks on the way are followed, & the last one too with follow
	// or a / at the end
	walk(i, path, follow, depth) {
		if (path.startsWith('/')) i = this.root;
		follow ||= path.endsWith('/');
		const parts = path.split('/').filter((p) => p && p !== '.');
		for (const [k, part] of parts.entries()) {
			if (part === '..') {
				this.dir(i);
				i = i.parent;
				continue;
			}
			const next = this.dir(i).get(part);
			if (!next) throw ENOENT;
			if (next.kind === LNK && (follow || k + 1 < parts.length)) {
				if (depth >= 40) throw ELOOP;
				i = this.walk(i, next.val, true, depth + 1);
			} else i = next;
		}
		if (path.endsWith('/')) this.dir(i);
		return i;
	}

	// The inode at a whole path. A symlink at the end is given itself when follow is false
	lookup(path, follow = true) {
		if (!path) throw ENOENT;
		return this.walk(this.root, path, follow, 0);
	}

	// lookup, but null when there's an error
	find(path) {
		try {
			return this.lookup(path);
		} catch {
			return null;
		}
	}

	// Where dir i is now
	pathOf(i) {
		let s = '';
		for (; i !== this.root; i = i.parent) {
			// one that was removed has no name
			if (i.nlink === 0) throw ENOENT;
			for (const [name, c] of i.parent.val) if (c === i) s = '/' + name + s;
		}
		return s || '/';
	}

	isDir(path) {
		return this.find(path)?.kind === DIR;
	}

	// Where a new name goes. It must not be there
	slot(path) {
		const [d, name] = this.parent(path);
		if (!name || name === '.' || name === '..' || d.val.has(name)) throw EEXIST;
		return [d, name];
	}

	make(path, kind, mode, val) {
		const [d, name] = this.slot(path);
		const i = this.inode(kind, mode, val);
		i.parent = d;
		d.val.set(name, i);
		this.touchDir(d);
		return i;
	}

	drop(i) {
		i.nlink = Math.max(0, i.nlink - 1);
		i.ctime = now();
	}

	remove(path, dir) {
		const [d, name] = this.parent(path);
		if (!name) throw EBUSY;
		if (name === '.' || name === '..') throw EINVAL;
		const i = d.val.get(name);
		if (!i) throw ENOENT;
		if (i.kind === DIR) {
			if (!dir) throw EISDIR;
			if (i.val.size) throw ENOTEMPTY;
		} else if (dir) throw ENOTDIR;
		d.val.delete(name);
		this.touchDir(d);
		this.drop(i);
	}

	// A new name to for what's at from. A symlink at from is linked itself unless follow
	link(from, to, follow) {
		const i = this.lookup(from, follow);
		if (i.kind === DIR) throw EPERM;
		const [d, name] = this.slot(to);
		d.val.set(name, i);
		this.touchDir(d);
		i.nlink++;
		i.ctime = now();
	}

	rename(from, to) {
		const [fd, fname] = this.parent(from);
		if (!fname || fname === '.' || fname === '..') throw EINVAL;
		const i = fd.val.get(fname);
		if (!i) throw ENOENT;
		const [td, tname] = this.parent(to);
		if (!tname || tname === '.' || tname === '..') throw EINVAL;
		const isdir = i.kind === DIR;
		// a dir can't go inside itself
		if (isdir) {
			for (let d = td; ; d = d.parent) {
				if (d === i) throw EINVAL;
				if (d === this.root) break;
			}
		}
		const old = td.val.get(tname);
		if (old) {
			if (old === i) return;
			if (old.kind === DIR) {
				if (!isdir) throw EISDIR;
				if (old.val.size) throw ENOTEMPTY;
			} else if (isdir) throw ENOTDIR;
			this.drop(old);
		}
		fd.val.delete(fname);
		td.val.set(tname, i);
		this.touchDir(fd);
		this.touchDir(td);
		i.ctime = now();
		if (isdir) i.parent = td;
	}

	// Sets a file's length, filling with zeros
	resize(i, n) {
		if (n > i.buf.length) {
			if (n > MAXFILE) throw EFBIG;
			let b;
			try {
				b = new Uint8Array(Math.max(n, Math.min(i.buf.length * 2, MAXFILE)));
			} catch {
				throw ENOSPC;
			}
			b.set(i.buf.subarray(0, i.size));
			i.buf = b;
		} else if (n < i.size) i.buf.fill(0, n, i.size);
		i.size = n;
		this.changed(i);
	}

	changed(i) {
		i.mtime = i.ctime = now();
		i.module = null;
	}

	write(i, b, at) {
		if (i.size < at + b.length) this.resize(i, at + b.length);
		i.buf.set(b, at);
		this.changed(i);
	}

	// what stat gives, besides the inode's own fields
	stat(i) {
		let size = 0;
		let nlink = i.nlink;
		if (i.kind === REG) size = i.size;
		else if (i.kind === LNK) size = i.val.length;
		else if (i.kind === DIR) {
			size = 4096;
			// a dir has a name in its parent, "." & each subdir's ".."
			if (nlink) {
				nlink = 2;
				for (const c of i.val.values()) if (c.kind === DIR) nlink++;
			}
		}
		return { size, nlink, rdev: i.kind === CHR ? i.val : 0 };
	}

	// bytes & inodes in use, for statvfs
	usage() {
		const seen = new Set();
		let size = 0;
		const add = (i) => {
			if (seen.has(i)) return;
			seen.add(i);
			if (i.kind === REG) size += i.size;
			else if (i.kind === DIR) for (const c of i.val.values()) add(c);
		};
		add(this.root);
		return [size, seen.size];
	}

	// Makes path's dirs, & the node at its end
	put(path, kind, mode, mtime, val) {
		let d = this.root;
		const parts = path.split('/').filter((p) => p && p !== '.');
		for (const [k, part] of parts.entries()) {
			let i = d.val.get(part);
			if (!i) {
				const last = k === parts.length - 1;
				i = this.inode(last ? kind : DIR, 0o755, last ? val : undefined);
				i.parent = d;
				d.val.set(part, i);
			}
			d = i;
		}
		d.mode = mode & 0o7777;
		d.atime = d.mtime = d.ctime = mtime;
	}

	addDevs() {
		for (const [name, n] of Object.entries({ ...DEV, urandom: DEV.random })) {
			if (!this.find('/dev/' + name)) this.put('/dev/' + name, CHR, 0o666, now(), n);
		}
	}

	loadTar(tar) {
		for (let at = 0; at + 512 <= tar.length && tar[at]; ) {
			const field = (a, n) => text(tar.subarray(at + a, at + a + n)).split('\0')[0];
			const oct = (a, n) => parseInt(field(a, n).trim(), 8) || 0;
			const size = oct(124, 12);
			const mode = oct(100, 8);
			const mtime = BigInt(oct(136, 12)) * 1000000000n;
			const pre = field(257, 5) === 'ustar' ? field(345, 155) : '';
			const name = (pre && pre + '/') + field(0, 100);
			const type = String.fromCharCode(tar[at + 156] || 48);
			if (type === '0') this.put(name, REG, mode, mtime, tar.slice(at + 512, at + 512 + size));
			else if (type === '5') this.put(name, DIR, mode, mtime);
			else if (type === '2') this.put(name, LNK, 0o777, mtime, field(157, 100));
			else if (type === '6') this.put(name, FIFO, mode, mtime);
			else if (type === '1') this.link('/' + field(157, 100), '/' + name, false);
			at += 512 + Math.ceil(size / 512) * 512;
		}
	}
}
