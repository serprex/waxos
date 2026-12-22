// Runs a program in a worker, giving it the imports host/src/wasi.rs does.
// What needs files, pipes or other processes is asked of kernel.js, & this worker sleeps until
// it answers. The rest is done here
import { views } from './kernel.js';
import { ns, random, bytes, text, EBADF, EFAULT, EINVAL } from './fs.js';

const SYSTEM = ['wasi_snapshot_preview1', 'waxos', 'math'];

// the most bytes one write takes; the count it gives says how far it got
const MAXIO = 1 << 28;

// a func that traps. Wasm can't catch a trap, so proc_exit uses it to end the program
const trap = new WebAssembly.Instance(
	new WebAssembly.Module(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 4, 1, 96, 0, 0, 3, 2, 1, 0, 7, 5, 1, 1, 116, 0, 0, 10, 5, 1, 3, 0, 0, 11])),
).exports.t;

const clock = (id) => (id === 0 ? performance.timeOrigin : 0) + performance.now();

// ---- enough of the wasm format to make a func of a given type

function reader(b, i) {
	return {
		u8: () => b[i++],
		u() {
			let n = 0;
			for (let k = 0; ; k += 7) {
				const c = b[i++];
				n |= (c & 127) << k;
				if (c < 128) return n >>> 0;
			}
		},
		skip: (n) => (i += n),
		at: () => i,
	};
}

// a module's sections by id: where each starts, where its contents do & its end
function sections(b) {
	const out = {};
	for (let i = 8; i < b.length; ) {
		const r = reader(b, i + 1);
		const n = r.u();
		out[b[i]] = [i, r.at(), r.at() + n];
		i = r.at() + n;
	}
	return out;
}

// the type index of func n of module b
function typeOf(b, n) {
	const s = sections(b);
	let k = 0;
	if (s[2]) {
		const r = reader(b, s[2][1]);
		// a value type: (ref ht) & (ref null ht) have a heap type after
		const val = () => [0x63, 0x64].includes(r.u8()) && r.u();
		const limits = () => {
			const f = r.u8();
			r.u();
			if (f & 1) r.u();
		};
		for (let c = r.u(); c > 0; c--) {
			r.skip(r.u());
			r.skip(r.u());
			const kind = r.u8();
			if (kind === 0) {
				const t = r.u();
				if (k++ === n) return t;
			} else if (kind === 1) (val(), limits());
			else if (kind === 2) limits();
			else if (kind === 3) (val(), r.u8());
			else (r.u8(), r.u());
		}
	}
	const r = reader(b, s[3][1]);
	r.u();
	for (; k < n; k++) r.u();
	return r.u();
}

// the bytes of module b's type t when b's types are func types with no group, else null
function lone(b, t) {
	const s = sections(b)[1];
	const r = reader(b, s[1]);
	const val = () => [0x63, 0x64].includes(r.u8()) && r.u();
	for (let i = 0, n = r.u(); i < n; i++) {
		const at = r.at();
		if (r.u8() !== 0x60) return null;
		for (let k = r.u(); k > 0; k--) val();
		for (let k = r.u(); k > 0; k--) val();
		// a named type's number means nothing in another module
		if (i === t) return b.subarray(at, r.at()).some((c) => c === 0x63 || c === 0x64) ? null : String(b.subarray(at, r.at()));
	}
	return null;
}

// A func of module b's type t that calls f. It's made by a module with the same types
// that imports f & exports it
function typed(b, t, f) {
	const leb = [];
	for (; t > 127; t >>>= 7) leb.push((t & 127) | 128);
	leb.push(t);
	const [from, , to] = sections(b)[1];
	const m = [0, 97, 115, 109, 1, 0, 0, 0, ...b.subarray(from, to)];
	m.push(2, 4 + leb.length, 1, 0, 0, 0, ...leb, 7, 4, 1, 0, 0, 0);
	return new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(m)), { '': { '': f } }).exports[''];
}

// ---- system calls

let post, ctl, val, sig, data;
// CPU times of the program before this one, when that ended with exec
let spent;

// Gets messages from the kernel: first the shared memory, then a program for each run
export function message(m, send) {
	if (m.mem) {
		post = send;
		({ ctl, val, sig, data } = views(m.mem));
	} else {
		const end = run(m);
		if (end) post(end);
	}
}

function run({ module, wasm, args, env, pid, exec }) {
	let mem;
	let status = null;
	// whether another program takes this one's place. The kernel has sent it already
	let replaced = false;
	const before = exec ? spent : [0, 0];
	// modules, errors & instances made with waxos calls. Handle h is objs[h - 1]
	const objs = [];
	// the bytes modules & instances were made from
	const code = new WeakMap();
	const t0 = performance.now();
	// ms spent in calls, & in those that waited, which isn't CPU time
	let sys = 0;
	let idle = 0;

	// Asks the kernel. Gives an errno; the result is in val, or data up to ctl[2]
	const call = (op, ...args) => {
		const t = performance.now();
		Atomics.store(ctl, 0, 0);
		const [u, s] = times();
		post({ op, args, cpu: u + s });
		// the notify of the last call can come late & wake this one, so look whether it was answered
		while (!Atomics.load(ctl, 0)) Atomics.wait(ctl, 0, 0);
		const d = performance.now() - t;
		if (ctl[3]) idle += d;
		else sys += d;
		return ctl[1];
	};
	const times = () => [before[0] + Math.max(0, performance.now() - t0 - sys - idle) * 1e6, before[1] + sys * 1e6];

	const u8 = () => new Uint8Array(mem.buffer);
	const view = () => new DataView(mem.buffer);
	// traps when n bytes at p aren't all in memory
	const within = (p, n) => {
		if ((p >>> 0) + (n >>> 0) > mem.buffer.byteLength) throw new WebAssembly.RuntimeError('out of bounds memory access');
	};
	const get = (p, n) => {
		p >>>= 0;
		n >>>= 0;
		// slice would cut it short
		within(p, n);
		return u8().slice(p, p + n);
	};
	const str = (p, n) => text(get(p, n));
	const put = (p, b) => u8().set(b, p >>> 0);
	const put32 = (p, v) => view().setUint32(p >>> 0, v, true);
	const put64 = (p, v) => view().setBigUint64(p >>> 0, BigInt(v), true);
	const get32 = (p) => view().getInt32(p >>> 0, true);
	const result = () => data.subarray(0, ctl[2]);
	const iovs = (p, n) => Array.from({ length: n }, (_, i) => [get32(p + 8 * i) >>> 0, get32(p + 8 * i + 4) >>> 0]);

	// calls whose result goes at res: as a number, or as bytes
	const num32 = (res, ...a) => {
		const e = call(...a);
		if (!e) put32(res, val[0]);
		return e;
	};
	const num64 = (res, ...a) => {
		const e = call(...a);
		if (!e) put64(res, val[0]);
		return e;
	};
	const blob = (res, ...a) => {
		const e = call(...a);
		if (!e) put(res, result());
		return e;
	};
	// bytes at buf & how many at res
	const sized = (buf, res, ...a) => {
		const e = blob(buf, ...a);
		if (!e) put32(res, ctl[2]);
		return e;
	};

	// lists of strings as args_get & environ_get give them: pointers, then the text
	const strings = (list, ptrs, buf) => {
		for (const [i, s] of list.entries()) {
			put32(ptrs + 4 * i, buf);
			put(buf, bytes(s + '\0'));
			buf += s.length + 1;
		}
		return 0;
	};
	const sizes = (list, count, size) => {
		put32(count, list.length);
		put32(size, list.reduce((n, s) => n + s.length + 1, 0));
		return 0;
	};
	// words each ending in a 0, as spawn takes them
	const words = (p, n) => {
		const w = str(p, n).split('\0');
		if (w.at(-1) === '') w.pop();
		return w;
	};

	const read = (fd, iv, n, off, res) => {
		const list = iovs(iv, n);
		for (const [p, len] of list) within(p, len);
		const e = call('read', fd, list.reduce((a, v) => a + v[1], 0), off);
		if (e) return e;
		let at = 0;
		for (const [p, len] of list) {
			const b = data.subarray(at, Math.min(at + len, ctl[2]));
			put(p, b);
			at += b.length;
		}
		put32(res, at);
		return 0;
	};
	const write = (fd, iv, n, off, res) => {
		const list = iovs(iv, n);
		const b = new Uint8Array(Math.min(list.reduce((a, v) => a + v[1], 0), MAXIO));
		let at = 0;
		for (const [p, len] of list) {
			// checks all of it, even when there's no room left
			const part = get(p, len).subarray(0, b.length - at);
			b.set(part, at);
			at += part.length;
		}
		return num32(res, 'write', fd, b, off);
	};

	// as poll in wasi.rs. With kids it can wait for commands to end too
	const poll = (subs, events, n, res, kids) => {
		n >>>= 0;
		// an answer from the kernel holds this many
		if (!n || n > data.length / 16) return EINVAL;
		const all = [];
		// what the kernel is asked about, & whose it is
		const ask = [];
		const whose = [];
		// ms until the first time is up
		let first = Infinity;
		for (let i = 0; i < n; i++) {
			const v = new DataView(get(subs + 48 * i, 48).buffer);
			const type = v.getUint8(8);
			const id = v.getInt32(16, true);
			const a = { data: v.getBigUint64(0, true), type, wait: Infinity, got: null };
			if (type === 0) {
				if (id < 0 || id > 3) {
					a.got = [EINVAL, 0, 0];
					first = 0;
				} else {
					let t = v.getBigUint64(24, true);
					if (v.getUint16(40, true) & 1) t -= ns(clock(id));
					a.wait = t > 0n ? Number(t) / 1e6 : 0;
					first = Math.min(first, a.wait);
				}
			} else if (type < (kids ? 4 : 3)) {
				ask.push([type, id]);
				whose.push(a);
			} else return EINVAL;
			all.push(a);
		}
		const t = performance.now();
		let got = 0;
		if (ask.length || first) {
			const e = call('poll', ask, first);
			if (e) return e;
			const r = new Int32Array(result().slice().buffer);
			got = r.length;
			for (let i = 0; i < r.length; i += 4) whose[r[i]].got = r.subarray(i + 1, i + 4);
		}
		// with nothing else ready, the first time is up
		const past = Math.max(performance.now() - t, got ? 0 : first);
		const ready = all.filter((a) => a.got || a.wait <= past);
		for (const [i, a] of ready.entries()) {
			const [err, size, gone] = a.got ?? [0, 0, 0];
			const v = new DataView(new ArrayBuffer(32));
			v.setBigUint64(0, a.data, true);
			v.setUint16(8, err, true);
			v.setUint8(10, a.type);
			v.setBigUint64(16, BigInt(size), true);
			v.setUint16(24, gone, true);
			put(events + 32 * i, new Uint8Array(v.buffer));
		}
		put32(res, ready.length);
		return 0;
	};

	const wasi = {
		args_sizes_get: (n, s) => sizes(args, n, s),
		args_get: (p, b) => strings(args, p, b),
		environ_sizes_get: (n, s) => sizes(env, n, s),
		environ_get: (p, b) => strings(env, p, b),
		proc_exit: (n) => {
			status = n;
			trap();
		},
		sched_yield: () => 0,
		clock_time_get: (id, _prec, p) => (put64(p, ns(clock(id))), 0),
		clock_res_get: (id, p) => {
			if (id < 0 || id > 3) return EINVAL;
			put64(p, 1000);
			return 0;
		},
		poll_oneoff: (subs, events, n, res) => poll(subs, events, n, res, false),
		random_get: (p, n) => {
			put(p, random(new Uint8Array(n >>> 0)));
			return 0;
		},
		fd_write: (fd, iv, n, res) => write(fd, iv, n, null, res),
		fd_read: (fd, iv, n, res) => read(fd, iv, n, null, res),
		fd_pwrite: (fd, iv, n, off, res) => write(fd, iv, n, Number(off), res),
		fd_pread: (fd, iv, n, off, res) => read(fd, iv, n, Number(off), res),
		fd_seek: (fd, off, whence, res) => num64(res, 'seek', fd, Number(off), whence),
		fd_tell: (fd, res) => num64(res, 'seek', fd, 0, 1),
		fd_sync: (fd) => call('sync', fd),
		fd_datasync: (fd) => call('sync', fd),
		fd_renumber: (from, to) => call('renumber', from, to),
		fd_close: (fd) => call('close', fd),
		fd_fdstat_get: (fd, p) => {
			const e = call('fdtype', fd);
			if (e) return e;
			// all rights
			const b = new Uint8Array(24).fill(255, 8);
			b[0] = val[0];
			call('flags', fd);
			b[2] = val[0];
			put(p, b);
			return 0;
		},
		fd_fdstat_set_flags: (fd, flags) => call('setflags', fd, flags),
		fd_filestat_get: (fd, p) => blob(p, 'fdfilestat', fd),
		path_filestat_get: (d, flags, p, n, res) => blob(res, 'filestat', d, str(p, n), (flags & 1) !== 0),
		fd_prestat_get: (fd, p) => {
			const e = call('prestat', fd);
			if (e) return e;
			// other fds have type 1, which libcs skip: they look from 3 up to the first that isn't open
			put32(p, ctl[2] ? 0 : 1);
			put32(p + 4, ctl[2]);
			return 0;
		},
		fd_prestat_dir_name: (fd, p, n) => {
			const e = call('prestat', fd);
			if (!e) put(p, result().subarray(0, n));
			return e || (ctl[2] ? 0 : EBADF);
		},
		// rights: 2 read, 64 write. fdflags 1 is append, & 4 is for a fifo not to wait
		path_open: (d, _df, p, n, of, rights, _ri, ff, res) =>
			num32(res, 'open', d, str(p, n), of, (rights & 2n) !== 0n, (rights & 64n) !== 0n, (ff & 1) !== 0, (ff & 4) !== 0),
		fd_readdir: (fd, buf, len, cookie, res) => sized(buf, res, 'readdir', fd, len >>> 0, Number(cookie)),
		path_create_directory: (d, p, n) => call('mkdir', d, str(p, n)),
		path_unlink_file: (d, p, n) => call('remove', d, str(p, n), false),
		path_remove_directory: (d, p, n) => call('remove', d, str(p, n), true),
		path_rename: (d1, p1, n1, d2, p2, n2) => call('rename', d1, str(p1, n1), d2, str(p2, n2)),
		path_link: (d1, flags, p1, n1, d2, p2, n2) => call('link', d1, str(p1, n1), d2, str(p2, n2), (flags & 1) !== 0),
		path_symlink: (p1, n1, d, p2, n2) => call('symlink', str(p1, n1), d, str(p2, n2)),
		path_readlink: (d, p, n, buf, len, res) => sized(buf, res, 'readlink', d, str(p, n), len >>> 0),
		path_filestat_set_times: (d, flags, p, n, at, mt, fst) => call('utimes', d, str(p, n), (flags & 1) !== 0, at, mt, fst),
		fd_filestat_set_times: (fd, at, mt, fst) => call('futimes', fd, at, mt, fst),
		fd_filestat_set_size: (fd, size) => call('truncate', fd, Number(size)),
	};

	// what spawn & exec are given: args, environment (null is ours) & pairs of its fd & ours
	const program = (argv, len, envp, envlen, fds, n) => [
		words(argv, len),
		envlen === -1 ? null : words(envp, envlen),
		Array.from({ length: n }, (_, i) => [get32(fds + 8 * i), get32(fds + 8 * i + 4)]),
	];
	// keeps o, giving its handle. An error's handle is given as less than 0
	const keep = (o, bad) => {
		let i = objs.indexOf(null);
		if (i < 0) i = objs.length;
		objs[i] = o;
		return bad ? -(i + 1) : i + 1;
	};
	const instance = (h) => (objs[h - 1] instanceof WebAssembly.Instance ? objs[h - 1] : null);
	const memory = (h) => Object.values(instance(h)?.exports ?? {}).find((e) => e instanceof WebAssembly.Memory);

	const waxos = {
		// as spawn & exec in wasi.rs
		spawn: (argv, len, envp, envlen, fds, n, res) => {
			if (n < 0 || n > 1024) return EINVAL;
			return num32(res, 'spawn', ...program(argv, len, envp, envlen, fds, n));
		},
		exec: (argv, len, envp, envlen, fds, n) => {
			if (n < 0 || n > 1024) return EINVAL;
			const e = call('exec', ...program(argv, len, envp, envlen, fds, n));
			if (e) return e;
			replaced = val[0] < 0;
			status = val[0];
			trap();
		},
		wait: (id, how, res) => {
			const e = call('wait', id, how);
			if (!e) put(res, result().subarray(0, how & 4 ? 12 : 8));
			return e;
		},
		poll: (subs, events, n, res) => poll(subs, events, n, res, true),
		times: (res) => {
			const e = call('kids');
			const k = new Float64Array(data.slice(0, 16).buffer);
			for (const [i, v] of [...times(), ...k].entries()) put64(res + 8 * i, Math.round(v));
			return e;
		},
		pipe: (res) => blob(res, 'pipe'),
		textfd: (p, n, res) => num32(res, 'textfd', get(p, n)),
		chdir: (p, n) => call('chdir', str(p, n)),
		getcwd: (p, n, res) => sized(p, res, 'getcwd', n),
		fdpath: (fd, p, n, res) => sized(p, res, 'fdpath', fd, n >>> 0),
		getpid: () => pid,
		getppid: () => (call('getppid'), val[0]),
		kill: (id, n) => call('kill', id, n),
		group: (how) => (call('group', how), val[0]),
		front: (g) => {
			call('front', g);
		},
		pgrp: (id, res) => blob(res, 'pgrp', id),
		setpgid: (id, g) => call('setpgid', id, g),
		setsid: () => call('setsid'),
		ttymay: (fd) => call('ttymay', fd),
		ttysize: (fd, rows, cols) => call('ttysize', fd, rows, cols),
		ttyget: (fd, res) => blob(res, 'ttyget', fd),
		ttyset: (fd, p) => call('ttyset', fd, get(p, 36)),
		signal: (n, how) => (call('signal', n, how), val[0]),
		sigtake: () => (Atomics.load(sig, 0) ? (call('sigtake'), val[0]) : 0),
		sigfrom: (n, res) => blob(res, 'sigfrom', n),
		hold: (mask, kids) => (call('hold', mask, kids !== 0), val[0]),
		timer: (id, n, at, every, res) => {
			// from now on, as clock 1 is this worker's own
			const left = at > 0n ? Math.max(Number(at) / 1e6 - clock(1), 1e-6) : at ? null : 0;
			const e = call('timer', id, n, left, Number(every) / 1e6);
			if (e) return e;
			for (const [i, v] of [...new Float64Array(result().slice().buffer)].entries()) put64(res + 8 * i, Math.round(v * 1e6));
			return 0;
		},
		title: (p, n) => {
			call('title', words(p, n));
		},
		proc: (id, p, n, res) => {
			const e = call('proc', id);
			if (e) return e;
			put(p, result().subarray(0, n >>> 0));
			put32(res, ctl[2]);
			return 0;
		},
		files: (id, p, n, res) => {
			const e = call('files', id);
			if (e) return e;
			put(p, result().subarray(0, n >>> 0));
			put32(res, ctl[2]);
			return 0;
		},
		module_new: (p, n) => {
			const b = get(p, n);
			try {
				const m = new WebAssembly.Module(b);
				code.set(m, b);
				return keep(m);
			} catch (e) {
				return keep(String(e.message), true);
			}
		},
		module_error: (h, p, n) => {
			const e = objs[Math.abs(h) - 1];
			if (typeof e !== 'string') return 0;
			const b = new TextEncoder().encode(e);
			put(p, b.subarray(0, Math.max(0, n)));
			return b.length;
		},
		// with like not null & of another type, it's a func of like's type that calls the export
		export_func: (h, p, n, like) => {
			const f = instance(h)?.exports[str(p, n)];
			if (typeof f !== 'function') return null;
			// an exported func's name is its number in its module
			if (!like) return f;
			const t = typeOf(wasm, +like.name);
			const b = code.get(objs[h - 1]);
			const same = lone(wasm, t);
			if (b && same && same === lone(b, typeOf(b, +f.name))) return f;
			return typed(wasm, t, (...a) => f(...a));
		},
		mem_read: (h, from, to, n) => {
			const m = memory(h);
			if (!m) return EBADF;
			from >>>= 0;
			to >>>= 0;
			n >>>= 0;
			if (from + n > m.buffer.byteLength || to + n > mem.buffer.byteLength) return EFAULT;
			put(to, new Uint8Array(m.buffer, from, n));
			return 0;
		},
		// grows the instance's memory if it's too small
		mem_write: (h, to, from, n) => {
			const m = memory(h);
			if (!m) return EBADF;
			const b = get(from, n);
			to >>>= 0;
			const more = to + b.length - m.buffer.byteLength;
			try {
				if (more > 0) m.grow(Math.ceil(more / 65536));
			} catch {
				return EFAULT;
			}
			new Uint8Array(m.buffer).set(b, to);
			return 0;
		},
		drop: (h) => {
			if (objs[h - 1]) objs[h - 1] = null;
		},
		stat: (p, n, follow, res) => blob(res, 'stat', str(p, n), follow !== 0),
		fstat: (fd, res) => blob(res, 'fstat', fd),
		chmod: (p, n, mode) => call('chmod', str(p, n), mode),
		chown: (p, n, uid, gid, follow) => call('chown', str(p, n), uid, gid, follow !== 0),
		fdchmod: (fd, mode) => call('fdchmod', fd, mode),
		fdchown: (fd, uid, gid) => call('fdchown', fd, uid, gid),
		lock: (fd, how, p) => {
			const v = new DataView(get(p, 24).buffer);
			const e = call('lock', fd, how, v.getInt32(0, true), Number(v.getBigUint64(8, true)), Number(v.getBigUint64(16, true)));
			if (e || how & 3) return e;
			const [what, id, from, n] = new Float64Array(result().slice().buffer);
			put32(p, what);
			if (what === 2) return 0;
			put32(p + 4, id);
			put64(p + 8, from);
			put64(p + 16, n);
			return 0;
		},
		umask: (mask) => (call('umask', mask), val[0]),
		mkfifo: (p, n, mode) => call('mknod', str(p, n), (mode & 0o7777) | 0o010000, 0),
		mknod: (p, n, mode, rdev) => call('mknod', str(p, n), mode, Number(rdev)),
		statvfs: (p, n, res) => blob(res, 'statvfs', str(p, n)),
	};

	const math = { fmod: (a, b) => a % b };
	for (const f of ['sin', 'cos', 'tan', 'asin', 'acos', 'atan', 'atan2', 'exp', 'log', 'pow']) math[f] = Math[f];

	// Makes an instance of m. Imports from the system's modules are the system's, rt.* are rt's exports,
	// & the rest are from's. With no rt, rt.* are from's too. __memory_base & __table_base are base & tbase
	const link = (m, rt, from, base = 0, tbase = 0) => {
		let me;
		const i32 = (n) => new WebAssembly.Global({ value: 'i32' }, n);
		const bases = { __memory_base: i32(base), __table_base: i32(tbase) };
		const system = {
			wasi_snapshot_preview1: wasi,
			math,
			waxos: {
				...waxos,
				instantiate: (h, r, base, tbase) => {
					const mod = objs[h - 1];
					if (!(mod instanceof WebAssembly.Module)) return keep('not a module', true);
					if (r && !instance(r)) return keep('rt is not an instance', true);
					try {
						const i = link(mod, instance(r), me, base, tbase);
						code.set(i, code.get(mod));
						return keep(i);
					} catch (e) {
						if (status !== null) throw e;
						return keep(String(e.message), true);
					}
				},
			},
		};
		const build = (wrap) => {
			const imports = {};
			for (const { module: a, name, kind } of WebAssembly.Module.imports(m)) {
				const own = SYSTEM.includes(a);
				let e = own ? system[a][name] : (bases[name] ?? (rt && a === 'rt' ? rt : from)?.exports[name]);
				if (e === undefined) throw new Error(`no import ${a}.${name}`);
				if (wrap && !own && kind === 'function') {
					const f = e;
					e = (...x) => f(...x);
				}
				(imports[a] ??= {})[name] = e;
			}
			return new WebAssembly.Instance(m, imports);
		};
		try {
			me = build(false);
		} catch (e) {
			// a func's type can differ only by its rec group: called from JS that doesn't matter
			if (!(e instanceof WebAssembly.LinkError)) throw e;
			me = build(true);
		}
		return me;
	};

	try {
		const i = link(module, null, null);
		mem = i.exports.memory;
		i.exports._start();
		status ??= 0;
	} catch (e) {
		if (status === null) {
			call('write', 2, new TextEncoder().encode(`${args[0]}: ${e?.message ?? e}\n`), null);
			status = 1;
		}
	}
	if (replaced) {
		spent = times();
		return null;
	}
	return { op: 'exit', status, times: times() };
}
