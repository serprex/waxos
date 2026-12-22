// The system that waxos programs run on in a browser or node: files, pipes & processes.
// It stands in for the kernel & waxhost, & gives what host/src/wasi.rs does.
// Each process is a worker, see proc.js. A system call is a message {op, args} to here; the worker
// then sleeps on memory it shares with us until reply puts the result there. So calls here never wait:
// one that can't be done yet is tried again when what it waits for changes
import {
	Fs, now, newPipe, random, bytes, text, DEV, FIFO, CHR, DIR, REG, LNK,
	EACCES, EAGAIN, EBADF, ECHILD, EDEADLK, EEXIST, EINTR, EINVAL, EIO, EISDIR, ENOENT, ENOSPC, ENOTDIR, ENOTSUP, ENOTTY, ENXIO, EPERM, EPIPE, ERANGE, ESPIPE, ESRCH,
} from './fs.js';

// spawn's fds are less than this
const MAXFD = 1024;
// how much a pipe holds before its writer waits
const PIPE_SIZE = 64 << 10;
// how much data a call can give
export const DATA = 1 << 20;
const HEAD = 32;
// The shared memory's parts. ctl is i32s: state, errno, length of data & whether the call waited. sig is 1 when
// there's a caught signal to take
export const views = (mem) => ({ ctl: new Int32Array(mem, 0, 4), val: new Float64Array(mem, 16, 1), sig: new Int32Array(mem, 24, 1), data: new Uint8Array(mem, HEAD) });
// what files can take up in all, as df shows it
const DISK = 1 << 30;
// idle workers kept ready, as starting one takes a while
const IDLE = 3;

// Signals, with Linux's numbers. As masks, signal n is bit n: those that stop a process, & those that
// do nothing if they aren't caught
const INT = 2;
const KILL = 9;
const HUP = 1;
const CHLD = 17;
const CONT = 18;
const STOP = 19;
const TSTP = 20;
const TTIN = 21;
const TTOU = 22;
const WINCH = 28;
const STOPS = (1 << STOP) | (1 << TSTP) | (1 << TTIN) | (1 << TTOU);
const NOTHING = (1 << CHLD) | (1 << CONT) | (1 << 23) | (1 << WINCH);

// Why a signal came, as Why in proc.rs. Codes are Linux's
const why = (pid = 0, code = 0, status = 0, over = 0) => ({ pid, code, status, over });
const EXITED = 1;
const KILLED = 2;
const STOPPED = 5;
const CONTINUED = 6;
const TIMER = -2;

// the terminal's characters at first, in ttyget's order, & where two of them are
const CHARS = new Uint8Array([4, 0, 127, 3, 21, 1, 28, 17, 19, 26, 0, 0]);
const MIN = 5;
const TIME = 10;

// thrown by a call that has to wait
const WAIT = Symbol('wait');

export class Kernel {
	// host has:
	//   worker(onmessage, onerror)  starts a worker running proc.js's run: gives { post, kill }
	//   tty                         whether the console is a terminal
	//   write(fd, bytes)            puts bytes on the console
	//   full()                      whether the console has too much to show yet. Call wrote() once it hasn't
	//   want()                      called when a program waits for input
	//   exit(status)                called when the first process ends
	//   modes(modes, chars)         called when a program changes the terminal's: [lines, echo, signals], & its characters,
	//                               as CHARS has them. See ttyget in wasi.rs
	//   size()                      the terminal's rows & columns, if it can tell
	constructor(host) {
		this.host = host;
		this.fs = new Fs();
		this.procs = new Map();
		this.idle = [];
		this.npid = 1;
		// input not read yet: lines, where an empty one is end of file. ended is for when there's no more
		this.input = [];
		this.ended = false;
		this.modes = [1, 1, 1];
		this.chars = CHARS;
		// whether only the group in front may write
		this.tostop = 0;
		// when a key was last typed
		this.last = 0;
		// the process group keys signal, or 0 for all
		this.front = 0;
		// the size a program said it has
		this.size = null;
		this.ttyWait = new Set();
		this.outWait = new Set();
	}

	boot(tar) {
		this.fs.loadTar(tar);
		this.fs.addDevs();
		while (this.idle.length < IDLE) this.idle.push(this.worker());
	}

	// Runs the first process: args, or the command in /etc/waxos/init. Gives its status when it can't
	start(args, cwd = '/', term = 'dumb') {
		if (!args.length) {
			const i = this.fs.find('/etc/waxos/init');
			args = i ? text(i.buf.subarray(0, i.size)).split(/\s+/).filter(Boolean) : [];
		}
		const dir = this.fs.lookup(cwd);
		const env = ['HOME=/', 'PATH=/bin', 'TERM=' + term, 'TMPDIR=/tmp', 'LC_ALL=C', 'MAIL=/var/mail/root'];
		this.npid = 1;
		this.front = 0;
		this.setModes([1, 1, 1], CHARS, 0);
		if (!args.length || !this.command(args[0], dir)) {
			this.host.write(2, bytes(`${args[0] ?? 'waxos'}: not found\n`));
			this.host.exit(127);
			return;
		}
		this.spawn(null, args, env, dir, 0o022, [0, 1, 2].map((n) => ({ t: 'con', n, r: !n || !!this.host.tty, w: n > 0 })));
	}

	// Input from the console; null is end of file
	typed(b) {
		this.input.push(b ?? new Uint8Array(0));
		this.last = performance.now();
		this.wake(this.ttyWait);
	}

	end() {
		this.ended = true;
		this.wake(this.ttyWait);
	}

	wrote() {
		this.wake(this.outWait);
	}

	setModes(m, chars, tostop) {
		this.modes = m;
		this.chars = chars;
		this.tostop = tostop;
		this.host.modes?.(m, chars);
	}

	// ^C, ^\ or ^Z sends signal n to the group in front. With none ^C goes to all in its session. When the first process doesn't deal with it, that one isn't ended, as there'd
	// be nothing left. If it then doesn't ask for input soon, it's in a loop, & is started again
	interrupt(n = INT) {
		const sh = this.procs.get(1);
		if (!sh) return;
		if (this.front) {
			this.input = [];
			for (const p of [...this.procs.values()]) if (p.group === this.front) this.signal(p, n);
			return;
		}
		if (n !== INT) return;
		this.input = [];
		for (const p of [...this.procs.values()]) if (p.session === 1 && (p !== sh || (sh.caught | sh.ignored) & (1 << INT))) this.signal(p, INT);
		if ((sh.caught | sh.ignored) & (1 << INT)) return;
		clearTimeout(this.restart);
		this.restart = setTimeout(() => {
			if (this.procs.get(1) !== sh || this.ttyWait.has(sh)) return;
			const cwd = sh.cwd.nlink ? this.fs.pathOf(sh.cwd) : '/';
			sh.parent = { gone: true };
			this.stop(sh, 130);
			this.stopAll();
			this.start([], cwd);
		}, 500);
	}

	// The terminal has another size: a WINCH for the group in front, or for all when there's none
	resized() {
		this.size = null;
		this.winch();
	}

	winch() {
		for (const p of [...this.procs.values()]) if (this.front ? p.group === this.front : p.session === 1) this.signal(p, WINCH);
	}

	stopAll() {
		for (const p of [...this.procs.values()]) if (p.pid !== 1) this.stop(p, 130);
	}

	// Ends p: with this status, or by signal sig
	stop(p, status, sig = 0) {
		if (p.w) {
			p.w.kill();
			// it may have sent more
			p.w.p = p.w = null;
		}
		this.exited(p, status, [0, 0], sig);
	}

	worker() {
		const mem = new SharedArrayBuffer(HEAD + DATA);
		const w = { p: null, ...views(mem) };
		const on = (m) => {
			const p = w.p;
			if (!p) return;
			if (p.stopped) {
				p.resume = () => on(m);
				return;
			}
			if (m.op === 'exit') {
				w.p = p.w = null;
				if (this.idle.length < IDLE) this.idle.push(w);
				else w.kill();
				this.exited(p, m.status, m.times);
				return;
			}
			p.call = m;
			p.st = null;
			p.cpu = m.cpu;
			p.busy = false;
			w.ctl[3] = 0;
			this.call(p);
		};
		const bad = (e) => {
			const p = w.p;
			this.idle = this.idle.filter((x) => x !== w);
			if (!p) return;
			this.say(p, `${p.args[0]}: ${e?.message ?? e}\n`);
			this.stop(p, 1);
		};
		Object.assign(w, this.host.worker(on, bad));
		w.post({ mem });
		return w;
	}

	// Runs a process's call, or tries it again
	call(p) {
		if (p.stopped) {
			p.resume = () => this.call(p);
			return;
		}
		let e = 0;
		let r;
		try {
			r = this[`sys_${p.call.op}`](p, ...p.call.args);
		} catch (x) {
			if (x === WAIT) return;
			if (typeof x !== 'number') console.error(x);
			e = typeof x === 'number' ? x : EIO;
		}
		this.answer(p, e, r);
	}

	answer(p, e, r) {
		// it may have ended itself
		if (!p.w) return;
		if (p.stopped) {
			p.resume = () => this.answer(p, e, r);
			return;
		}
		p.busy = true;
		p.since = performance.now();
		const { ctl, val, data } = p.w;
		ctl[1] = e;
		ctl[2] = 0;
		if (r instanceof Uint8Array) {
			data.set(r);
			ctl[2] = r.length;
		} else val[0] = r ?? 0;
		Atomics.store(ctl, 0, 1);
		Atomics.notify(ctl, 0);
	}

	// Makes p's call wait until wake(q) for one of the queues qs, or until ms went by
	wait(p, qs, ms = Infinity) {
		// a signal that came since its last call
		if (p.pending & p.caught && !qs.includes(this.outWait)) {
			this.undo(p);
			throw EINTR;
		}
		p.w.ctl[3] = 1;
		p.waits = true;
		p.on = qs;
		for (const q of qs) q.add(p);
		// a longer time than setTimeout takes is waited for in parts
		if (ms < Infinity) p.timer = setTimeout(() => (this.unwait(p), this.call(p)), Math.min(Math.ceil(ms), 2 ** 31 - 1));
		throw WAIT;
	}

	// p's call ends with EINTR. A fifo that waited for its other end was open already
	undo(p) {
		if (p.call.op === 'open' && p.st) this.sys_close(p, p.st.fd);
	}

	unwait(p) {
		// the lock it waits for
		p.want = null;
		for (const q of p.on) q.delete(p);
		p.waits = false;
		p.on = [];
		clearTimeout(p.timer);
	}

	wake(q) {
		for (const p of [...q]) {
			if (!q.has(p)) continue;
			this.unwait(p);
			this.call(p);
		}
	}

	// ---- processes

	// The program file for a command name, as find in wasi.rs. cwd is the current dir's inode
	command(name, cwd) {
		const path = name.includes('/') ? this.from(cwd, name) : '/bin/' + name;
		for (const p of [path, path + '.wasm']) {
			const i = this.fs.find(p);
			if (i?.kind === REG) return [p, i];
		}
		return null;
	}

	// The program for args, which a script changes to its interpreter's. Else why it can't run, & the status for that
	load(args, cwd) {
		let [path, i] = this.command(args[0], cwd);
		let b = i.buf.subarray(0, i.size);
		if (b[0] === 35 && b[1] === 33) {
			// a script: "#!interp arg" runs interp arg file args.. All after interp is one arg
			const end = b.indexOf(10);
			const [, interp, arg] = /^(\S*)\s*(.*)$/.exec(text(b.subarray(2, end < 0 ? b.length : end)).trim());
			const c = this.command(interp, cwd);
			args = [interp, ...(arg ? [arg] : []), path, ...args.slice(1)];
			i = c?.[1];
			b = i?.buf.subarray(0, i.size);
			// an interpreter can't be a script
			if (!i || (b[0] === 35 && b[1] === 33)) return { args, why: `${path}: bad interpreter ${interp}`, status: 126 };
		}
		try {
			i.module ??= new WebAssembly.Module(b);
		} catch (e) {
			return { args, why: `${args[0]}: not a wasm program or a #! script: ${e.message}`, status: 1 };
		}
		return { args, module: i.module, wasm: b.slice() };
	}

	// Gives p its fds: files has what's open at each
	setFds(p, files) {
		const old = p.fds;
		p.fds = Array.from(files, (f) => (f ? { f: this.hold(f), given: true } : null));
		// 3 & 4, unless it was given those
		this.add(p, { t: 'dir', pre: '.' });
		this.add(p, { t: 'dir', pre: '/' });
		for (const e of old) if (e) this.release(e.f);
	}

	// Starts a process. files has what's open at each of its fds
	spawn(parent, args, env, cwd, umask, files) {
		const { why, status, ...prog } = this.load(args, cwd);
		const p = { pid: this.npid++, parent, args: prog.args, env, cwd, umask, fds: [], live: new Map(), done: new Map(), kids: [0, 0], ended: new Set(), on: [], w: null };
		// its process group & session, & the group of those it starts, as group in wasi.rs
		const kids = parent?.group_ ?? -3;
		Object.assign(p, { group: kids > 0 ? kids : kids ? p.pid : parent.group, group_: 0, session: kids === -3 ? p.pid : parent.session });
		if (kids === -2) this.front = p.pid;
		// signals: masks of those it ignores, as its parent does, catches & has to deal with. held is those that wait while
		// they aren't caught, & kidheld that of those it starts. why has the last of each
		const held = parent?.kidheld ?? 0;
		Object.assign(p, { ignored: parent?.ignored ?? 0, caught: 0, pending: 0, held, kidheld: held, nostop: false, why: [], stopped: false, stopsig: 0, resume: null });
		p.timers = new Map();
		// for proc: when it started, its CPU time in ns at its last call, & whether it has run since then
		Object.assign(p, { start: now(), cpu: 0, busy: true, since: performance.now() });
		this.setFds(p, files);
		this.procs.set(p.pid, p);
		parent?.live.set(p.pid, p);
		if (why) {
			this.say(p, why + '\n');
			// the parent has to hear of the pid first
			queueMicrotask(() => this.exited(p, status, [0, 0]));
			return p.pid;
		}
		p.w = this.idle.shift() ?? this.worker();
		p.w.p = p;
		p.w.sig[0] = 0;
		// the next command won't have to wait for a worker to start
		if (!this.idle.length) this.idle.push(this.worker());
		p.w.post({ ...prog, env, pid: p.pid });
		return p.pid;
	}

	// A process ended, by signal sig if that's not 0. t is its CPU time in ns, user & system
	exited(p, status, t, sig = 0) {
		if (!this.procs.has(p.pid)) return;
		// the groups that may have no one to look after them now
		const groups = new Set([...this.procs.values()].filter((o) => (o === p || o.parent === p) && this.linked(o)).map((o) => o.group));
		this.procs.delete(p.pid);
		this.unwait(p);
		p.gone = true;
		for (const g of groups) {
			const all = this.group(g);
			if (this.orphaned(g) && all.some((o) => o.stopped)) for (const o of all) (this.signal(o, HUP), this.signal(o, CONT));
		}
		for (const e of p.fds) {
			if (!e) continue;
			this.unlock(p, e.f);
			this.release(e.f);
		}
		p.fds = [];
		for (const id of p.timers.keys()) this.stopTimer(p, id);
		const par = p.parent;
		if (!par) {
			this.stopAll();
			this.host.exit(status);
		} else if (!par.gone) {
			par.done.set(p.pid, [status, t[0] + p.kids[0], t[1] + p.kids[1], sig]);
			// so it asks for the signal, also when this ends its wait
			if (par.w && par.caught & (1 << CHLD)) Atomics.store(par.w.sig, 0, 1);
			this.wake(par.ended);
			this.signal(par, CHLD, sig ? why(p.pid, KILLED, sig) : why(p.pid, EXITED, status));
		}
	}

	// Writes to p's stderr for us, if it can be done now
	say(p, s) {
		const f = p.fds[2]?.f;
		const b = bytes(s);
		if (f?.t === 'con') this.host.write(2, b);
		else if (f?.t === 'pipe' || f?.i?.kind === FIFO) this.pushPipe(f.p ?? f.i.val, b);
		else if (f?.i?.kind === REG) {
			this.fs.write(f.i, b, f.append ? f.i.size : f.pos);
			f.pos += b.length;
		}
	}

	// ---- open files. An f is shared by each fd that has it, with refs counting those. t is
	// con, file, pipe or dir. All but dirs have r & w, for whether it can be read & written. The console
	// has n, a file i, pos & append, a pipe p & a dir i or pre. nb is O_NONBLOCK. A fd has given if our parent gave it

	// the pipe behind f, if there is one
	pipeOf(f) {
		return f.t === 'pipe' ? f.p : f.i?.kind === FIFO ? f.i.val : null;
	}

	hold(f) {
		const p = this.pipeOf(f);
		if (p && !f.refs) {
			if (f.r) (p.readers++, p.ropens++);
			if (f.w) (p.writers++, p.wopens++);
		}
		f.refs = (f.refs ?? 0) + 1;
		return f;
	}

	release(f) {
		if (--f.refs) return;
		if (f.i?.locks) this.free(f.i, f);
		const p = this.pipeOf(f);
		if (!p) return;
		if (f.r) p.readers--;
		if (f.w) p.writers--;
		// a fifo nobody has open forgets what it held
		if (!p.readers && !p.writers) (p.bufs = []), (p.size = 0);
		this.wake(p.wait);
	}

	add(p, f) {
		let n = p.fds.findIndex((e) => !e);
		if (n < 0) n = p.fds.length;
		p.fds[n] = { f: this.hold(f) };
		return n;
	}

	fd(p, n) {
		const e = p.fds[n];
		if (!e) throw EBADF;
		return e;
	}

	// The file at fd n, for calls that need an offset
	file(p, n) {
		const { f } = this.fd(p, n);
		if (f.t !== 'file') throw ESPIPE;
		return f;
	}

	seekable(p, n) {
		const f = this.file(p, n);
		if (f.i.kind === FIFO) throw ESPIPE;
		return f;
	}

	pushPipe(q, b) {
		if (!b.length) return;
		q.bufs.push(b);
		q.size += b.length;
		this.wake(q.wait);
	}

	readPipe(p, q, n, nb) {
		if (!q.size) {
			if (q.writers && n && nb) throw EAGAIN;
			if (q.writers && n) this.wait(p, [q.wait]);
			return new Uint8Array(0);
		}
		const out = new Uint8Array(Math.min(n, q.size));
		let at = 0;
		while (at < out.length) {
			const b = q.bufs[0];
			const k = Math.min(b.length, out.length - at);
			out.set(b.subarray(0, k), at);
			at += k;
			if (k === b.length) q.bufs.shift();
			else q.bufs[0] = b.subarray(k);
		}
		q.size -= at;
		// later, as this call must be answered first
		queueMicrotask(() => this.wake(q.wait));
		return out;
	}

	group(g) {
		return [...this.procs.values()].filter((o) => o.group === g);
	}

	// Whether p has a parent that can look after its group: one in its session but another group
	linked(p) {
		const q = p.parent;
		return !!q && !q.gone && q.session === p.session && q.group !== p.group;
	}

	// Whether none in group g has such a parent, so if one stopped nobody would have it go on
	orphaned(g) {
		return !this.group(g).some((o) => this.linked(o));
	}

	// Returns when p may use the terminal now. If it isn't in the group in front, its own group gets signal n: TTIN to
	// read it, or TTOU to change it, & with TOSTOP to write
	behind(p, n) {
		if (!this.front || p.group === this.front || p.session !== 1 || !this.host.tty) return;
		const b = 1 << n;
		if ((p.ignored | p.held) & b) {
			if (n === TTOU) return;
			throw EIO;
		}
		if (this.orphaned(p.group)) throw EIO;
		for (const o of this.group(p.group)) this.signal(o, n);
		if (p.caught & b) throw EINTR;
		// it's asked again once it goes on
		if (p.stopped) p.resume = () => this.call(p);
		throw WAIT;
	}

	// how many bytes of input there are
	have() {
		return this.input.reduce((n, b) => n + b.length, 0);
	}

	// How many ms a read of up to n keys, from time since, still waits. With no MIN it waits for a key till TIME is up. With
	// one, TIME counts from the last key, once there is one
	keysLeft(n, since) {
		const min = this.chars[MIN];
		const time = this.chars[TIME] * 100;
		const have = this.have();
		if (have >= Math.max(1, Math.min(min, n)) || (!min && !time)) return 0;
		if (!time || (min && !have)) return Infinity;
		return (min ? Math.max(since, this.last) : since) + time - performance.now();
	}

	readTty(p, n, nb) {
		if (!n) return new Uint8Array(0);
		this.behind(p, TTIN);
		if (!this.modes[0] && !this.ended) {
			p.st ??= performance.now();
			const left = this.keysLeft(n, p.st);
			if (left > 0 || !this.have()) this.host.want();
			if (left > 0) {
				if (!nb) this.wait(p, [this.ttyWait], left);
				if (!this.have()) throw EAGAIN;
			} else if (!this.have()) return new Uint8Array(0);
		}
		// each key is an input of its own when it's not a line at a time
		while (!this.modes[0] && this.input.length > 1 && this.input[0].length < n) {
			this.input.splice(0, 2, new Uint8Array([...this.input[0], ...this.input[1]]));
		}
		const b = this.input[0];
		if (!b) {
			if (this.ended) return new Uint8Array(0);
			this.host.want();
			if (nb) throw EAGAIN;
			this.wait(p, [this.ttyWait]);
		}
		if (n >= b.length) return this.input.shift();
		this.input[0] = b.subarray(n);
		return b.subarray(0, n);
	}

	// Reads up to n bytes, at off or where f is
	sys_read(p, fd, n, off) {
		const { f } = this.fd(p, fd);
		if (off !== null) this.seekable(p, fd);
		if (!f.r) throw EBADF;
		if (off < 0) throw EINVAL;
		n = Math.min(n, DATA);
		if (f.t === 'con') return this.readTty(p, n, f.nb);
		const q = this.pipeOf(f);
		if (q) return this.readPipe(p, q, n, f.nb);
		const i = f.i;
		if (i.kind === CHR) {
			if (i.val === DEV.tty) return this.readTty(p, n, f.nb);
			const b = new Uint8Array(i.val === DEV.null ? 0 : n);
			return i.val === DEV.random ? random(b) : b;
		}
		const at = off ?? f.pos;
		const b = i.buf.subarray(Math.min(at, i.size), Math.min(at + n, i.size));
		i.atime = now();
		if (off === null) f.pos += b.length;
		return b;
	}

	// Writes all of b
	sys_write(p, fd, b, off) {
		const { f } = this.fd(p, fd);
		if (off !== null) this.seekable(p, fd);
		if (!f.w) throw EBADF;
		if (off < 0) throw EINVAL;
		if (f.t === 'con' || (f.i?.kind === CHR && f.i.val === DEV.tty)) {
			if (this.tostop) this.behind(p, TTOU);
			if (this.host.full?.()) {
				if (f.nb) throw EAGAIN;
				this.wait(p, [this.outWait]);
			}
			this.host.write(f.n ?? 1, b);
			return b.length;
		}
		const q = this.pipeOf(f);
		if (q) {
			// st is how much went in so far
			p.st ??= 0;
			while (p.st < b.length) {
				if (!q.readers) throw EPIPE;
				const room = PIPE_SIZE - q.size;
				if (f.nb && !p.st && room < Math.min(b.length, 4096)) throw EAGAIN;
				if ((f.nb || (p.st && p.pending & p.caught)) && room <= 0) return p.st;
				if (room <= 0) this.wait(p, [q.wait]);
				const part = b.subarray(p.st, p.st + room);
				p.st += part.length;
				this.pushPipe(q, part);
			}
			return b.length;
		}
		if (f.i.kind === CHR) {
			if (f.i.val === DEV.full) throw ENOSPC;
			return b.length;
		}
		const at = off ?? (f.append ? f.i.size : f.pos);
		this.fs.write(f.i, b, at);
		if (off === null) f.pos = at + b.length;
		return b.length;
	}

	sys_seek(p, fd, off, whence) {
		const f = this.seekable(p, fd);
		if (whence > 2) throw EINVAL;
		if (f.i.kind === CHR) return 0;
		const to = off + [0, f.pos, f.i.size][whence];
		if (to < 0) throw EINVAL;
		return (f.pos = to);
	}

	// When a read or write of fd wouldn't wait: how many bytes it can move if known, & 1 if a pipe's
	// other end is gone. Else null, & what to wait for is put on on
	ready(p, fd, write, on) {
		const { f } = this.fd(p, fd);
		if (f.t === 'dir') throw ENOTSUP;
		const q = this.pipeOf(f);
		if ((q || f.t === 'con') && !(write ? f.w : f.r)) throw EBADF;
		if (q) {
			const n = write ? Math.max(0, PIPE_SIZE - q.size) : q.size;
			const gone = !(write ? q.readers : q.writers);
			if (n || gone) return [n, +gone];
			on.push(q.wait);
			return null;
		}
		if (f.t !== 'con' && !(f.i.kind === CHR && f.i.val === DEV.tty)) return [0, 0];
		const keys = this.chars[TIME] ? 1 : Math.max(1, this.chars[MIN]);
		if (write ? !this.host.full?.() : this.ended || (this.modes[0] ? this.input.length : this.have() >= keys)) return [0, 0];
		if (!write) this.host.want();
		on.push(write ? this.outWait : this.ttyWait);
		return null;
	}

	// Waits up to ms for one of list: [type, id], with type 1 to read fd id, 2 to write it, or 3 for the
	// command with pid id to end, any with -1. Gives 4 i32s for each that's ready: its place in list,
	// error, bytes & whether the other end is gone
	sys_poll(p, list, ms) {
		p.st ??= { until: performance.now() + ms };
		const out = [];
		const on = [];
		for (const [i, [type, id]] of list.entries()) {
			try {
				let r = [0, 0];
				if (type < 3) r = this.ready(p, id, type === 2, on);
				else if (!this.children(p, id).some((o) => p.done.has(o.pid))) {
					if (!this.children(p, id).length) throw ECHILD;
					on.push(p.ended);
					r = null;
				}
				if (r) out.push(i, 0, ...r);
			} catch (e) {
				if (typeof e !== 'number') throw e;
				out.push(i, e, 0, 0);
			}
		}
		const left = p.st.until - performance.now();
		if (!out.length && left > 0) this.wait(p, on, left);
		return new Uint8Array(new Int32Array(out).buffer);
	}

	sys_sync(p, fd) {
		const { f } = this.fd(p, fd);
		if (f.t !== 'file' && f.t !== 'dir') throw EINVAL;
	}

	sys_renumber(p, from, to) {
		const e = this.fd(p, from);
		const old = this.fd(p, to);
		if (from === to) return;
		p.fds[to] = e;
		p.fds[from] = null;
		this.unlock(p, old.f);
		this.release(old.f);
	}

	sys_close(p, fd) {
		const e = this.fd(p, fd);
		p.fds[fd] = null;
		this.unlock(p, e.f);
		this.release(e.f);
	}

	// as fd_fdstat_set_flags in wasi.rs
	sys_setflags(p, fd, flags) {
		const { f } = this.fd(p, fd);
		if (f.t === 'dir') return;
		f.nb = (flags & 4) !== 0;
		if (f.i?.kind === REG) f.append = (flags & 1) !== 0;
	}

	sys_flags(p, fd) {
		const { f } = this.fd(p, fd);
		return (f.append ? 1 : 0) | (f.nb ? 4 : 0);
	}

	// ---- locks, as locks.rs has them. A file's are in its inode: { by, write, from, to }, by being a process or an open file

	// takes away all of an owner's
	free(i, by) {
		if (!i.locks) return;
		i.locks = i.locks.filter((o) => o.by !== by);
		this.wakeLater(i.lockWait);
	}

	// p closed f, so it has no more locks on that file
	unlock(p, f) {
		if (f.i) this.free(f.i, p);
	}

	// once the call that's being done is answered
	wakeLater(q) {
		if (q.size) queueMicrotask(() => this.wake(q));
	}

	// those in the way of w, a lock by w.by on w.i
	clashes(w) {
		return w.i.locks.filter((o) => o.by !== w.by && (o.write || w.write) && o.from < w.to && w.from < o.to);
	}

	// Whether one that's in the way of w waits for p, maybe through others, as want in locks.rs
	stuck(p, w, seen = new Set()) {
		return this.clashes(w).some(({ by }) => {
			if (!by.pid || seen.has(by)) return false;
			seen.add(by);
			return by === p || (by.want && this.stuck(p, by.want, seen));
		});
	}

	// Gives the first that's in the way as what, pid, from & how many
	sys_lock(p, fd, how, what, from, n) {
		const { f } = this.fd(p, fd);
		const i = f.i;
		if (i?.kind !== REG) throw EINVAL;
		i.locks ??= [];
		i.lockWait ??= new Set();
		const by = how & 4 ? f : p;
		const to = n ? from + n : Infinity;
		const w = { i, by, write: what === 1, from, to };
		const first = what === 2 ? null : this.clashes(w).sort((a, b) => a.from - b.from)[0];
		if (!(how & 3)) {
			const r = first ? [+first.write, first.by.pid ?? -1, first.from, first.to === Infinity ? 0 : first.to - first.from] : [2, 0, 0, 0];
			return new Uint8Array(new Float64Array(r).buffer);
		}
		if (first) {
			if ((how & 3) === 1) throw EAGAIN;
			if (by === p) {
				if (this.stuck(p, w)) throw EDEADLK;
				p.want = w;
			}
			this.wait(p, [i.lockWait]);
		}
		i.locks = i.locks.flatMap((o) => {
			if (o.by !== by || o.from >= to || from >= o.to) return [o];
			// what sticks out on either side stays
			return [{ ...o, to: from }, { ...o, from: to }].filter((o) => o.from < o.to);
		});
		if (what !== 2) i.locks.push(w);
		this.wakeLater(i.lockWait);
	}

	// WASI's file type for a fd. A char device means a terminal
	sys_fdtype(p, fd) {
		const { f } = this.fd(p, fd);
		if (f.t === 'con') return this.host.tty ? 2 : 0;
		if (f.t === 'pipe') return 0;
		return f.t === 'dir' ? 3 : f.i.kind === CHR ? (f.i.val === DEV.tty ? 2 : 0) : ftype(f.i);
	}

	// the name of a dir given to every program, or nothing for other fds
	sys_prestat(p, fd) {
		return bytes(this.fd(p, fd).f.pre ?? '');
	}

	// ---- paths

	dirPath(p, f) {
		return f.pre === '/' ? '/' : this.fs.pathOf(f.pre ? p.cwd : f.i);
	}

	// The whole path for name from dir i
	from(i, name) {
		return name.startsWith('/') ? name : join(this.fs.pathOf(i), name);
	}

	// The whole path for name from dir fd d. With d null it's from the current dir
	path(p, d, name) {
		if (d === null) return this.from(p.cwd, name);
		const e = this.fd(p, d);
		if (e.f.t !== 'dir') throw ENOTDIR;
		return join(this.dirPath(p, e.f), name);
	}

	// what's open in fd, or null for the console & pipes
	inodeOf(p, fd) {
		const { f } = this.fd(p, fd);
		if (f.pre) return f.pre === '.' ? p.cwd : this.fs.root;
		return f.i ?? null;
	}

	// WASI's filestat. null is the console
	filestat(i) {
		if (!i) return u64s(0, 0, 2, 0, 0, 0, 0, 0);
		const { size, nlink } = this.fs.stat(i);
		return u64s(1, i.ino, ftype(i), nlink, size, i.atime, i.mtime, i.ctime);
	}

	// waxos.stat's result, as putstat in wasi.rs. null is the console
	putstat(i) {
		const t = now();
		const s = i ? this.fs.stat(i) : { size: 0, nlink: 1, rdev: 0x401 };
		i ??= { ino: 0, kind: CHR, mode: 0o620, uid: 0, gid: 0, atime: t, mtime: t, ctime: t };
		return u64s(
			i.ino ? 1 : 0, i.ino, pair(i.kind | i.mode, s.nlink), pair(i.uid, i.gid),
			s.size, i.atime, i.mtime, i.ctime, Math.ceil(s.size / 512), s.rdev,
		);
	}

	sys_fdfilestat(p, fd) {
		return this.filestat(this.inodeOf(p, fd));
	}

	sys_filestat(p, d, name, follow) {
		return this.filestat(this.fs.lookup(this.path(p, d, name), follow));
	}

	sys_stat(p, name, follow) {
		return this.putstat(this.fs.lookup(this.path(p, null, name), follow));
	}

	sys_fstat(p, fd) {
		// a pipe has only its mode & a link
		if (this.fd(p, fd).f.t === 'pipe') return u64s(0, 0, pair(FIFO | 0o600, 1), 0, 0, 0, 0, 0, 0, 0);
		return this.putstat(this.inodeOf(p, fd));
	}

	// path_open: oflags 1 create, 2 directory, 4 excl, 8 trunc. With nb calls don't wait
	sys_open(p, d, name, of, read, write, append, nb) {
		// st is set when this waits for the other end of a fifo: our fd & how often that end was opened
		if (p.st) {
			const q = p.fds[p.st.fd].f.i.val;
			if (q[p.st.key] === p.st.n) this.wait(p, [q.wait]);
			return p.st.fd;
		}
		const path = this.path(p, d, name);
		if (of & 2 || (!(of & 1) && this.fs.isDir(path))) {
			const i = this.fs.lookup(path);
			this.fs.dir(i);
			return this.add(p, { t: 'dir', i });
		}
		const w = write || (of & 9) !== 0 || append;
		const r = read || !w;
		if (append && of & 8) throw EINVAL;
		const excl = (of & 5) === 5;
		let i;
		try {
			i = this.fs.lookup(path, !excl);
		} catch (e) {
			if (e !== ENOENT || !(of & 1)) throw e;
			i = this.fs.make(path, REG, 0o666 & ~p.umask);
			of &= ~4;
		}
		if (excl && of & 4) throw EEXIST;
		if (i.kind === DIR) throw EISDIR;
		if (i.kind === REG && of & 8 && i.size) this.fs.resize(i, 0);
		const q = i.kind === FIFO ? i.val : null;
		if (q && nb && !r && !q.readers) throw ENXIO;
		const fd = this.add(p, { t: 'file', i, pos: 0, append, r, w, nb });
		if (q) {
			this.wake(q.wait);
			// opening one end of a fifo waits for the other
			if (!nb && !(r && w) && !(r ? q.writers : q.readers)) {
				const key = r ? 'wopens' : 'ropens';
				p.st = { fd, key, n: q[key] };
				this.wait(p, [q.wait]);
			}
		}
		return fd;
	}

	// Entries from number cookie: next cookie u64, inode u64, name length u32, type u8, 3 pad, the name.
	// A full buffer tells the caller there may be more
	sys_readdir(p, fd, len, cookie) {
		const f = this.fd(p, fd).f;
		if (f.t !== 'dir') throw ENOTDIR;
		const dir = this.fs.dir(this.fs.lookup(this.dirPath(p, f)));
		const names = [...dir.keys()].sort();
		len = Math.min(len, DATA);
		const out = new Uint8Array(len);
		let at = 0;
		for (let k = cookie; k < names.length && at < len; k++) {
			const name = names[k];
			const i = dir.get(name);
			const e = new Uint8Array(24 + name.length);
			const v = new DataView(e.buffer);
			v.setBigUint64(0, BigInt(k + 1), true);
			v.setBigUint64(8, BigInt(i.ino), true);
			v.setUint32(16, name.length, true);
			e[20] = ftype(i);
			e.set(bytes(name), 24);
			out.set(e.subarray(0, len - at), at);
			at += Math.min(e.length, len - at);
		}
		return out.subarray(0, at);
	}

	sys_mkdir(p, d, name) {
		this.fs.make(this.path(p, d, name), DIR, 0o777 & ~p.umask);
	}

	sys_remove(p, d, name, dir) {
		this.fs.remove(this.path(p, d, name), dir);
	}

	sys_rename(p, d1, a, d2, b) {
		this.fs.rename(this.path(p, d1, a), this.path(p, d2, b));
	}

	sys_link(p, d1, a, d2, b, follow) {
		this.fs.link(this.path(p, d1, a), this.path(p, d2, b), follow);
	}

	sys_symlink(p, to, d, name) {
		if (!to) throw ENOENT;
		this.fs.make(this.path(p, d, name), LNK, 0o777, to);
	}

	sys_readlink(p, d, name, len) {
		const i = this.fs.lookup(this.path(p, d, name), false);
		if (i.kind !== LNK) throw EINVAL;
		return bytes(i.val).subarray(0, Math.min(len, DATA));
	}

	// flags as WASI's fstflags: 1 atime is given, 2 atime is now, 4 mtime is given, 8 mtime is now
	setTimes(i, at, mt, flags) {
		const t = now();
		if (flags & 3) i.atime = flags & 2 ? t : at;
		if (flags & 12) i.mtime = flags & 8 ? t : mt;
		i.ctime = t;
	}

	sys_utimes(p, d, name, follow, at, mt, flags) {
		this.setTimes(this.fs.lookup(this.path(p, d, name), follow), at, mt, flags);
	}

	sys_futimes(p, fd, at, mt, flags) {
		const { f } = this.fd(p, fd);
		if (f.pre || f.t === 'pipe' || f.t === 'con') throw EINVAL;
		this.setTimes(this.inodeOf(p, fd), at, mt, flags);
	}

	sys_truncate(p, fd, size) {
		const { f } = this.fd(p, fd);
		if (f.t !== 'file' || !f.w || f.i.kind !== REG || size < 0) throw EINVAL;
		this.fs.resize(f.i, size);
	}

	sys_chmod(p, name, mode) {
		this.setMode(this.fs.lookup(this.path(p, null, name)), mode);
	}

	sys_fdchmod(p, fd, mode) {
		this.setMode(this.changeable(p, fd), mode);
	}

	// the inode behind fd, when it has one to change
	changeable(p, fd) {
		const i = this.inodeOf(p, fd);
		if (!i) throw EINVAL;
		return i;
	}

	setMode(i, mode) {
		i.mode = mode & 0o7777;
		i.ctime = now();
	}

	sys_chown(p, name, uid, gid, follow) {
		this.setOwner(this.fs.lookup(this.path(p, null, name), follow), uid, gid);
	}

	sys_fdchown(p, fd, uid, gid) {
		this.setOwner(this.changeable(p, fd), uid, gid);
	}

	setOwner(i, uid, gid) {
		if (uid >= 0) i.uid = uid;
		if (gid >= 0) i.gid = gid;
		i.ctime = now();
	}

	sys_umask(p, mask) {
		const old = p.umask;
		p.umask = mask & 0o777;
		return old;
	}

	// makes a fifo, a file or one of the devices we have
	sys_mknod(p, name, mode, rdev) {
		const kind = mode & 0o170000 || REG;
		const path = this.path(p, null, name);
		if (kind === CHR ? !Object.values(DEV).includes(rdev) : kind !== FIFO && kind !== REG) throw EPERM;
		this.fs.make(path, kind, mode & ~p.umask, kind === CHR ? rdev : undefined);
	}

	// 6 u64s: block size, blocks, free blocks, free blocks for users, inodes, free inodes
	sys_statvfs(p, name) {
		this.fs.lookup(this.path(p, null, name));
		const [size, n] = this.fs.usage();
		const free = Math.max(0, Math.floor((DISK - size) / 4096));
		const inodes = 1 << 20;
		return u64s(4096, DISK / 4096, free, free, inodes, Math.max(0, inodes - n));
	}

	sys_chdir(p, name) {
		const i = this.fs.lookup(this.path(p, null, name));
		this.fs.dir(i);
		p.cwd = i;
	}

	sys_getcwd(p, len) {
		const d = this.fs.pathOf(p.cwd);
		if (d.length > len) throw ERANGE;
		return bytes(d);
	}

	sys_fdpath(p, fd, len) {
		const { f } = this.fd(p, fd);
		if (f.t !== 'dir') throw ENOTDIR;
		const d = this.dirPath(p, f);
		if (d.length > len) throw ERANGE;
		return bytes(d);
	}

	// ---- what the shell needs

	sys_pipe(p) {
		const q = newPipe();
		const r = this.add(p, pipeEnd(q, true));
		const w = this.add(p, pipeEnd(q, false));
		return new Uint8Array(new Int32Array([r, w]).buffer);
	}

	// a fd to read b from, with nothing more to come
	sys_textfd(p, b) {
		const q = newPipe();
		this.pushPipe(q, b);
		return this.add(p, pipeEnd(q, true));
	}

	// What spawn & exec share: checks args & gives the files for its fds. Those are
	// the fds we were given, then list changes them: pairs of its fd & ours, or -1 to close it
	prepare(p, args, list) {
		const files = p.fds.map((e) => (e?.given ? e.f : null));
		for (const [to, from] of list) {
			if (to < 0 || to >= MAXFD) throw EBADF;
			const f = from === -1 ? null : this.fd(p, from).f;
			// it gets preopened dirs of its own
			files[to] = f?.pre ? { t: 'dir', i: this.inodeOf(p, from) } : f;
		}
		// 0 to 2 are never free, or the next file opened would be taken for stdout.
		// Closed ones read as end of file, & can't be written to
		for (let i = 0; i < 3; i++) files[i] ??= pipeEnd(newPipe(), !i);
		if (!args.length || !this.command(args[0], p.cwd)) throw ENOENT;
		// a relative path is from our current dir
		if (args[0].includes('/')) args[0] = this.from(p.cwd, args[0]);
		return files;
	}

	// env null is ours
	sys_spawn(p, args, env, list) {
		const files = this.prepare(p, args, list);
		return this.spawn(p, args, env ?? p.env, p.cwd, p.umask, files);
	}

	// Runs a program in p's place, & in its worker once the old one has stopped. Gives -1, or the
	// status to exit with when it can't run
	sys_exec(p, args, env, list) {
		const old = p.fds;
		this.setFds(p, this.prepare(p, args, list));
		// locks on files it no longer has go
		for (const e of old) if (e?.f.i && !p.fds.some((n) => n?.f.i === e.f.i)) this.unlock(p, e.f);
		const { why, status, ...prog } = this.load(args, p.cwd);
		p.args = prog.args;
		p.env = env ?? p.env;
		p.caught = 0;
		p.pending &= ~NOTHING;
		for (const id of p.timers.keys()) if (id) this.stopTimer(p, id);
		p.w.sig[0] = 0;
		if (why) {
			this.say(p, why + '\n');
			return status;
		}
		p.w.post({ ...prog, env: p.env, pid: p.pid, exec: true });
		return -1;
	}

	// Those p started & hasn't waited for that pid means, as wait in wasi.rs has it
	children(p, pid) {
		return [...p.live.values()].filter((o) => pid === -1 || (pid > 0 ? o.pid === pid : o.group === (pid ? -pid : p.group)));
	}

	// Gives a pid, its status & signal as i32s. how is as in wasi.rs
	sys_wait(p, pid, how) {
		const kids = this.children(p, pid);
		const hit = how & 32 ? 0 : kids.find((o) => p.done.has(o.pid))?.pid;
		const d = p.done.get(hit);
		if (d) {
			if (!(how & 16)) {
				p.done.delete(hit);
				p.live.delete(hit);
				p.kids[0] += d[1];
				p.kids[1] += d[2];
			}
			return new Uint8Array(new Int32Array([hit, d[0], d[3]]).buffer);
		}
		if (!kids.length) throw ECHILD;
		const o = kids.find((o) => o.stopsig && !p.done.has(o.pid) && how & (o.stopsig === CONT ? 8 : 2));
		if (o) {
			const r = new Uint8Array(new Int32Array([o.pid, 256 + o.stopsig, -o.stopsig]).buffer);
			if (!(how & 16)) o.stopsig = 0;
			return r;
		}
		if (how & 1) return new Uint8Array(12);
		this.wait(p, [p.ended]);
	}

	// ---- signals

	// Sends signal n to p. y is why
	signal(p, n, y = why()) {
		const b = 1 << n;
		if (n === CONT) p.pending &= ~STOPS;
		else if (b & STOPS) p.pending &= ~(1 << CONT);
		if (p.ignored & b || (b & NOTHING && !(p.caught & b))) {
			if (n === CONT) this.go(p);
			return;
		}
		const last = p.why[n];
		if (!(p.pending & b)) p.why[n] = y;
		else if (y.code === TIMER && last.code === TIMER && last.status === y.status) last.over += 1 + y.over;
		p.pending |= b;
		if (n === CONT) this.go(p);
		else this.act(p);
	}

	// Has a stopped process go on
	go(p) {
		if (p.stopped) {
			p.stopped = false;
			p.stopsig = CONT;
			this.moved(p, CONTINUED, CONT);
		}
		this.act(p);
		// what it did while it was stopped waited for this
		const f = p.resume;
		p.resume = null;
		if (p.w) f?.();
	}

	// p stopped or went on, by signal n. Its parent may wait for that. Told later, as p may be in the middle of a call
	moved(p, code, n) {
		const par = p.parent;
		queueMicrotask(() => {
			if (!par || par.gone) return;
			this.wake(par.ended);
			if (!par.nostop) this.signal(par, CHLD, why(p.pid, code, n));
		});
	}

	// Does what the signals that came to p do. Caught ones wait for sigtake, & end the call it waits in
	act(p) {
		if (!this.procs.has(p.pid)) return;
		if (p.pending & (1 << KILL)) return this.stop(p, 128 + KILL, KILL);
		const keep = p.caught | p.held;
		if (p.pending & STOPS & ~keep) {
			const b = p.pending & STOPS & ~keep;
			const sig = (p.stopsig = 31 - Math.clz32(b & -b));
			p.pending &= ~STOPS | keep;
			p.stopped = true;
			this.moved(p, STOPPED, sig);
		}
		if (p.stopped) return;
		const end = p.pending & ~keep;
		if (end) {
			const n = 31 - Math.clz32(end & -end);
			return this.stop(p, 128 + n, n);
		}
		if (!(p.pending & p.caught) || !p.w) return;
		Atomics.store(p.w.sig, 0, 1);
		// what's shown on the console isn't cut short
		if (!p.waits || p.on.includes(this.outWait)) return;
		this.unwait(p);
		// part of a write may be done
		if (p.call.op === 'write' && p.st) this.answer(p, 0, p.st);
		else {
			this.undo(p);
			this.answer(p, EINTR);
		}
	}

	// Whether p is the one with pid top or one it started, or one those started, while the ones between still run
	under(p, top) {
		while (p && !p.gone && p.pid > top) p = p.parent;
		return p?.pid === top && !p.gone;
	}

	// as kill in wasi.rs
	sys_kill(p, pid, n) {
		if (n < 0 || n > 31) throw EINVAL;
		const to = [...this.procs.values()].filter((o) => (pid === -1 ? o.pid !== 1 && o !== p : pid > 0 ? o.pid === pid : (pid && o.group === -pid) || this.under(o, pid ? -pid : p.pid)));
		if (!to.length) throw ESRCH;
		if (n) for (const o of to) if (!o.gone) this.signal(o, n, why(p.pid));
	}

	sys_group(p, how) {
		p.group_ = Math.max(how, -3);
		return p.group;
	}

	sys_pgrp(p, pid) {
		const o = pid ? this.procs.get(pid) : p;
		if (!o) throw ESRCH;
		return new Uint8Array(new Int32Array([o.group, o.session, this.front]).buffer);
	}

	sys_setpgid(p, pid, g) {
		if (pid && pid !== p.pid) throw p.live.has(pid) ? EACCES : ESRCH;
		const there = [...this.procs.values()].some((o) => o.group === g && o.session === p.session);
		if (p.session === p.pid || (g !== p.pid && !there)) throw EPERM;
		p.group = g;
	}

	sys_setsid(p) {
		for (const o of this.procs.values()) if (o.group === p.pid) throw EPERM;
		p.group = p.session = p.pid;
	}

	sys_front(p, g) {
		this.front = Math.max(g, 0);
		this.wake(this.ttyWait);
	}

	// fd's file, if it's the terminal
	tty(p, fd) {
		const { f } = this.fd(p, fd);
		if (!this.host.tty || (f.t !== 'con' && !(f.i?.kind === CHR && f.i.val === DEV.tty))) throw ENOTTY;
	}

	sys_ttyget(p, fd) {
		this.tty(p, fd);
		const m = new Int32Array([...this.modes, ...(this.size ?? this.host.size?.() ?? [0, 0]), this.tostop]);
		return new Uint8Array([...new Uint8Array(m.buffer), ...this.chars]);
	}

	sys_ttymay(p, fd) {
		this.tty(p, fd);
		this.behind(p, TTOU);
	}

	sys_ttyset(p, fd, b) {
		this.sys_ttymay(p, fd);
		const m = [...new Int32Array(b.slice(0, 24).buffer)].map((v) => +(v !== 0));
		this.setModes(m.slice(0, 3), b.slice(24, 36), m[5]);
	}

	sys_ttysize(p, fd, rows, cols) {
		this.sys_ttymay(p, fd);
		const old = this.size ?? this.host.size?.() ?? [0, 0];
		this.size = [rows & 0xffff, cols & 0xffff];
		if (String(old) !== String(this.size)) this.winch();
	}

	// Sets what signal n does: 0 the default, 1 nothing, 2 it's caught, 3 the same but not when one stops or goes on. Gives what it did, or -1
	sys_signal(p, n, how) {
		if (n < 1 || n > 31 || how < 0 || how > 3) return -1;
		const b = 1 << n;
		const old = p.ignored & b ? 1 : p.caught & b ? (n === CHLD && p.nostop ? 3 : 2) : 0;
		if (n === KILL || n === STOP) return old;
		p.ignored = how === 1 ? p.ignored | b : p.ignored & ~b;
		p.caught = how >= 2 ? p.caught | b : p.caught & ~b;
		if (n === CHLD) p.nostop = how === 3;
		if (how === 1 || (!how && b & NOTHING)) p.pending &= ~b;
		this.act(p);
		return old;
	}

	// the next caught signal that came, or 0
	sys_sigtake(p) {
		const got = p.pending & p.caught;
		const b = got & -got;
		p.pending &= ~b;
		if (!(p.pending & p.caught)) p.w.sig[0] = 0;
		return b && 31 - Math.clz32(b);
	}

	sys_sigfrom(p, n) {
		if (n < 1 || n > 31) throw EINVAL;
		const y = p.why[n] ?? why();
		return new Uint8Array(new Int32Array([y.pid, y.code, y.status, y.over]).buffer);
	}

	// as hold in wasi.rs
	sys_hold(p, mask, kids) {
		const old = p.held;
		p.kidheld = mask & ~(1 | (1 << KILL) | (1 << STOP));
		if (!kids) {
			p.held = p.kidheld;
			this.act(p);
		}
		return old;
	}

	// as timer in wasi.rs, but at is ms from now, 0 to stop it & null to change nothing. every is ms too. Gives both, in ms
	sys_timer(p, id, sig, at, every) {
		if (id < 0 || id > 63 || sig < 0 || sig > 31 || every < 0) throw EINVAL;
		const t = p.timers.get(id);
		const old = t ? [Math.max(t.at - performance.now(), 1e-6), t.every] : [0, 0];
		if (at !== null) this.stopTimer(p, id);
		if (at) this.startTimer(p, id, { sig, at: performance.now() + at, every: every && Math.max(every, 1) });
		return new Uint8Array(new Float64Array(old).buffer);
	}

	stopTimer(p, id) {
		clearTimeout(p.timers.get(id)?.on);
		p.timers.delete(id);
	}

	startTimer(p, id, t) {
		p.timers.set(id, t);
		const wait = () => {
			// a longer time than setTimeout takes is waited for in parts
			t.on = setTimeout(up, Math.min(Math.max(Math.ceil(t.at - performance.now()), 0), 2 ** 31 - 1));
		};
		const up = () => {
			const late = performance.now() - t.at;
			if (late < 0) return wait();
			const over = t.every && Math.floor(late / t.every);
			t.at += (over + 1) * t.every;
			if (t.every) wait();
			else p.timers.delete(id);
			// 0 is alarm's
			if (t.sig) this.signal(p, t.sig, id ? why(p.pid, TIMER, id, over) : why());
		};
		wait();
	}

	ppid(p) {
		return p.parent ? (p.parent.gone ? 1 : p.parent.pid) : 0;
	}

	sys_getppid(p) {
		return this.ppid(p);
	}

	sys_title(p, args) {
		p.args = args;
	}

	// as proc in wasi.rs. There's no way to see how much memory a worker has
	sys_proc(p, pid) {
		const o = [...this.procs.values()].filter((o) => o.pid >= pid).sort((a, b) => a.pid - b.pid)[0];
		if (!o) throw ESRCH;
		const args = bytes(o.args.map((a) => a + '\0').join(''));
		const state = o.stopped ? 'T' : o.busy || o === p ? 'R' : 'S';
		const cpu = o.cpu + (o.busy ? (performance.now() - o.since) * 1e6 : 0);
		const b = new Uint8Array(40 + args.length);
		b.set(new Uint8Array(new Uint32Array([o.pid, this.ppid(o), state.charCodeAt(0), args.length]).buffer));
		b.set(u64s(o.start, Math.round(cpu), 0), 16);
		b.set(args, 40);
		return b.subarray(0, DATA);
	}

	// as files in wasi.rs
	sys_files(p, pid) {
		const o = this.procs.get(pid);
		if (!o) throw ESRCH;
		const all = [];
		const add = (i, how, fd) => i && all.push(...u64s(1, i.ino, pair(how.charCodeAt(0), fd)));
		add(o.cwd, 'c', 0);
		add(this.fs.find('/'), 'r', 0);
		o.fds.forEach((e, n) => {
			const f = e?.f;
			if (f?.t === 'file') add(f.i, 'f', n);
			else if (f?.t === 'dir' && !f.pre) add(f.i, 'f', n);
			else if (f?.t === 'con') add(this.fs.find('/dev/console'), 'f', n);
		});
		return new Uint8Array(all).subarray(0, DATA);
	}

	// the CPU times of the commands p waited for
	sys_kids(p) {
		return new Uint8Array(new Float64Array(p.kids).buffer);
	}
}

// an open file for the read or write end of pipe p
const pipeEnd = (p, r) => ({ t: 'pipe', p, r, w: !r });

// numbers as the bytes of u64s
const u64s = (...a) => new Uint8Array(new BigUint64Array(a.map(BigInt)).buffer);
// two u32s as one u64
const pair = (lo, hi) => BigInt(lo) | (BigInt(hi) << 32n);

function join(dir, name) {
	return name.startsWith('/') ? name : dir.replace(/\/$/, '') + '/' + name;
}

// WASI's file type. It has none for a fifo
function ftype(i) {
	return { [CHR]: 2, [DIR]: 3, [REG]: 4, [LNK]: 7 }[i.kind] ?? 0;
}
