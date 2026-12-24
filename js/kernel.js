// Runs waxos's programs in node, see node.js. The system itself is os/ in wasm: files, pipes, processes, signals & the terminal.
// This is its host, & only this thread calls it. It starts a worker for each program, see proc.js, does the calls they send,
// shows what they write & passes on what's typed
import {
  random,
  bytes,
  text,
  STATE,
  RES,
  USED,
  SIG,
  FIXED,
  DATA,
  DONE,
  WAIT,
  GONE,
} from "./os.js";

// idle workers kept ready, as starting one takes a while
const IDLE = 3;
// events, as EV_ in os/ has them
const [START, EXEC, HALT, MODES, WANT, TICK, OUT, KILL, FORGET] = [
  1, 2, 3, 4, 5, 6, 7, 8, 9,
];
const INT = 2;
const ENOMEM = 48;
const ENOSYS = 52;
// a worker keeps this much of os's memory for its calls. One that needs more gives it back
const KEEP = 2 << 20;

export class Kernel {
  // host has:
  //   worker(onmessage, onerror)  starts a worker running proc.js's message: gives { post, kill }
  //   tty                         whether the console is a terminal
  //   write(fd, bytes)            puts bytes on the console
  //   busy()                      how many of those bytes aren't shown yet, if it can tell. Call wrote() when that's less
  //   want()                      called when a program waits for input
  //   exit(status)                called when the first process ends
  //   modes(modes, chars)         called when a program changes the terminal's: [lines, echo, signals], & its characters,
  //                               see tty_chars in os/tty.wa
  //   size()                      the terminal's rows & columns, if it can tell
  //   real(u8, op, ...)           the computer's own files, if it has them, see real.js
  //   net(u8, op, ...)            its network, see net.js. Call net() when something may have happened there
  // module is os/alone.wa's
  constructor(host, module) {
    this.host = host;
    this.idle = [];
    // workers by their number
    this.workers = new Map();
    this.nworker = 0;
    // compiled programs, by the number os keeps with their file
    this.modules = new Map();
    this.nmodule = 0;
    this.os = new WebAssembly.Instance(module, {
      host: {
        now: () => performance.timeOrigin + performance.now(),
        random: (p, n) => void random(this.u8.subarray(p, p + n)),
        answer: (n, ...a) => this.answer(this.workers.get(n), ...a),
        signaled: (n, on) => Atomics.store(this.workers.get(n).ctl, SIG, on),
        real: (...a) => this.host.real?.(this.u8, ...a) ?? -ENOSYS,
        net: (...a) => this.host.net?.(this.u8, ...a) ?? -ENOSYS,
      },
    }).exports;
    this.os.init(+!!host.tty);
    // os's calls: [module, name, kinds of args], as os_names in os.wa has them. Their place in here is their number
    this.calls = [];
    for (let p = this.os.name(); this.u8[p]; ) {
      const s = text(this.u8.subarray(p, this.u8.indexOf(0, p)));
      const [name, kinds] = s.slice(1).split(" ");
      this.calls.push([s[0], name, kinds.match(/[>=<o]\d+|[a-zA-Z]/g) ?? []]);
      p += s.length + 1;
    }
  }

  // os's memory, which is another buffer once it grew
  see() {
    const b = this.os.memory.buffer;
    if (b === this.b8?.buffer) return;
    this.b8 = new Uint8Array(b);
    this.b32 = new Int32Array(b);
  }
  get u8() {
    this.see();
    return this.b8;
  }
  get i32() {
    this.see();
    return this.b32;
  }

  // copies b to os's memory. It has to be dropped, unless os keeps it
  put(b) {
    const p = this.os.new(b.length || 1);
    if (!p) throw new Error("no memory");
    this.u8.set(b, p);
    return p;
  }

  boot(tar) {
    const e = this.os.tar(this.put(tar), tar.length);
    if (e) throw new Error(`can't read the tar: error ${e}`);
    while (this.idle.length < IDLE) this.idle.push(this.worker());
  }

  // Has the computer's own dir at our path at, both strings with a char for each byte. Gives an errno
  real(dir, at) {
    const p = [dir, at].map((s) => this.put(bytes(s)));
    const e = this.os.real(p[0], dir.length, p[1], at.length);
    for (const x of p) this.os.drop(x);
    return e;
  }

  // Runs the first process: args, or the command in /etc/waxos/init
  start(args, cwd = "/", term = "dumb") {
    const list = (a) => bytes(a.map((s) => s + "\0").join(""));
    const a = list(args);
    const env = list([
      "HOME=/",
      "PATH=/bin",
      "TERM=" + term,
      "TMPDIR=/tmp",
      "LC_ALL=C",
    ]);
    const dir = bytes(cwd);
    const size = this.host.size?.();
    if (size) this.os.resized(...size);
    const p = [a, env, dir].map((b) => this.put(b));
    this.os.boot(p[0], a.length, p[1], env.length, p[2], dir.length);
    for (const x of p) this.os.drop(x);
    this.events();
  }

  // Input from the console; null is end of file
  typed(b) {
    b ??= new Uint8Array(0);
    const p = this.put(b);
    this.os.typed(p, b.length);
    this.os.drop(p);
    this.events();
  }

  end() {
    this.os.eof();
    this.events();
  }

  // n of the bytes os gave were taken, & more of the console's may have been shown
  wrote(n = 0) {
    this.os.shown(n, this.host.busy?.() ?? 0);
    this.events();
  }

  net() {
    this.os.net();
    this.events();
  }

  // a key sends signal n
  interrupt(n = INT) {
    this.os.key(n);
    this.events();
  }

  resized() {
    this.os.resized(...this.host.size());
    this.events();
  }

  tick() {
    const ms = this.os.tick();
    clearTimeout(this.timer);
    // a longer time than setTimeout takes is waited for in parts
    if (ms < 2 ** 42)
      this.timer = setTimeout(
        () => this.tick(),
        Math.min(Math.max(Math.ceil(ms), 0), 2 ** 31 - 1),
      );
    this.events();
  }

  worker() {
    // at & room are its part of os's memory. sys is the ns its program's calls took
    const w = {
      n: ++this.nworker,
      pid: 0,
      ctl: new Int32Array(new SharedArrayBuffer(16)),
      buf: null,
      at: 0,
      room: 0,
      sys: 0,
    };
    const on = (m) => {
      if (!this.workers.has(w.n)) return;
      if (m.say) this.say(w.pid, m.say);
      else if (m.exit !== undefined)
        this.os.exit(w.n, w.pid, m.exit, m.user, w.sys);
      else this.call(w, m);
      this.events();
    };
    const bad = (e) => {
      if (!this.workers.has(w.n)) return;
      if (w.pid) this.fail(w.pid, `${e?.message ?? e}\n`, w);
      else this.kill(w);
    };
    Object.assign(w, this.host.worker(on, bad));
    this.workers.set(w.n, w);
    w.post({ ctl: w.ctl, calls: this.calls });
    return w;
  }

  // Does a call. m has its number, op, the CPU time so far, user, & what's in the buffer: size bytes to copy, & all with those
  // that os fills. ptrs has a bit for each arg that's a place in there, & at iov is one more.
  // How many bytes os put after size is in the word at count, times unit, or without count os knows
  call(w, m) {
    const t = performance.now();
    // a new one, as the last was too small, or too large to keep
    if (m.buf) w.buf = new Uint8Array(m.buf);
    if (m.all > w.room) {
      this.os.drop(w.at);
      w.room = (m.all + 0xffff) & ~0xffff;
      w.at = this.os.new(w.room);
      if (!w.at) {
        w.room = 0;
        return this.answer(w, DONE, ENOMEM, 0);
      }
    }
    const { at } = w;
    const { u8, i32 } = this;
    u8.set(w.buf.subarray(0, m.size), at);
    for (let i = 0; m.ptrs >> i; i++)
      if ((m.ptrs >> i) & 1) i32[at / 4 + 2 * i] += at;
    if (m.iov) i32[(at + m.iov) / 4] += at;
    w.m = m;
    this.os.call(w.n, w.pid, m.op, at, m.user, w.sys);
    w.sys += (performance.now() - t) * 1e6;
  }

  // Answers w's call & wakes it. Doesn't call os, which may be halfway through something
  answer(w, state, r, used) {
    // one that ends itself is told twice
    if (!w || Atomics.load(w.ctl, STATE) !== WAIT) return;
    const { ctl, m, at } = w;
    // what it wrote only counts when it gives 0
    if (state === DONE && !r) {
      const { u8, i32 } = this;
      w.buf.set(u8.subarray(at + FIXED, at + DATA), FIXED);
      const n = m.count ? i32[(at + m.count) / 4] * m.unit : used;
      if (m.all > m.size)
        w.buf.set(u8.subarray(at + m.size, at + m.size + n), m.size);
    }
    ctl[RES] = r;
    ctl[USED] = used;
    Atomics.store(ctl, STATE, state);
    Atomics.notify(ctl, STATE);
    // its program does nothing more, so it can have another
    if (state === GONE) this.free(w);
  }

  // w has no program any more
  free(w) {
    w.pid = 0;
    this.idle.push(w);
  }

  kill(w) {
    this.workers.delete(w.n);
    this.idle = this.idle.filter((x) => x !== w);
    w.kill();
    this.os.drop(w.at);
  }

  // writes b to a process's stderr
  say(pid, b) {
    const p = this.put(b);
    this.os.say(pid, p, b.length);
    this.os.drop(p);
  }

  // Ends a program that can't go on, after saying why, & its worker w if it has one
  fail(pid, why, w) {
    this.say(pid, new TextEncoder().encode(why));
    this.os.exit(0, pid, 1, 0, 0);
    // not sooner, as os may still look at its args
    if (w) this.kill(w);
    this.events();
  }

  // Does what os asks for, after each call to it
  events() {
    // what it does can make more of them
    if (this.doing) return;
    this.doing = true;
    try {
      for (let kind; (kind = this.os.event()); )
        this.event(kind, this.os.event_a(), this.os.event_b());
      while (this.idle.length > IDLE) this.kill(this.idle[0]);
      for (const w of this.workers.values()) {
        if (w.room > KEEP && Atomics.load(w.ctl, STATE) !== WAIT) {
          this.os.drop(w.at);
          w.at = w.room = 0;
        }
      }
    } finally {
      this.doing = false;
    }
  }

  event(kind, a, b) {
    switch (kind) {
      case START:
      case EXEC:
        return this.program(a, kind === EXEC);
      case HALT:
        return this.host.exit(a);
      case MODES: {
        const p = this.os.modes() / 4;
        const c = this.os.chars();
        return this.host.modes?.(
          [...this.i32.subarray(p, p + 3)],
          this.u8.slice(c, c + 12),
        );
      }
      case WANT:
        return this.host.want();
      case TICK:
        return this.tick();
      case OUT: {
        const n = this.i32[b / 4];
        const out = this.u8.slice(b + 8, b + 8 + n);
        this.os.drop(b);
        this.host.write(a, out);
        return this.wrote(n);
      }
      case KILL:
        return this.workers.has(a) && this.kill(this.workers.get(a));
      case FORGET:
        this.modules.delete(a);
    }
  }

  // Starts process p's program: in an idle worker, or in its own when it's in place of another
  program(p, exec) {
    const at = this.os.new(36);
    if (!at) throw new Error("no memory");
    this.os.program(p, at);
    const [pid, file, len, slot, args, argz, env, envz, n] = this.i32.slice(
      at / 4,
      at / 4 + 9,
    );
    this.os.drop(at);
    const list = (p, n) =>
      text(this.u8.subarray(p, p + n))
        .split("\0")
        .slice(0, -1);
    const m = { args: list(args, argz), env: list(env, envz), pid, exec };
    let w = this.workers.get(n);
    let prog = this.modules.get(this.i32[slot / 4]);
    if (!prog) {
      prog = {};
      try {
        const wasm = this.u8.slice(file, file + len);
        prog.module = new WebAssembly.Module(wasm);
        // only export_func needs the bytes
        if (
          WebAssembly.Module.imports(prog.module).some(
            (i) => i.name === "export_func",
          )
        )
          prog.wasm = wasm;
      } catch (e) {
        if (w) this.free(w);
        return this.fail(
          pid,
          `${m.args[0]}: not a wasm program or a #! script: ${e.message}\n`,
        );
      }
      this.modules.set((this.i32[slot / 4] = ++this.nmodule), prog);
    }
    if (!exec) {
      w = this.idle.shift() ?? this.worker();
      // it may have ended meanwhile
      if (!this.os.bind(pid, w.n)) return void this.idle.push(w);
      w.sys = 0;
      // the next command won't have to wait for a worker to start
      if (!this.idle.length) this.idle.push(this.worker());
    }
    if (!w) return;
    w.pid = pid;
    w.post({ ...m, ...prog });
  }
}
