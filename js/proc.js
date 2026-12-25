// Runs a program in a worker, giving it its imports.
// What needs files, pipes or other processes is os's to do: this sends kernel.js a message & sleeps till it's answered, see os.js.
// The rest is done here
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
  EXEC,
} from "./os.js";

const EBADF = 8;
const EFAULT = 21;
const ENOTSUP = 58;
const EINVAL = 28;
const ENOMEM = 48;
const SYSTEM = ["wasi_snapshot_preview1", "waxos", "math"];

// What the kernel says of what went wrong, for what V8 does. Other engines' own words are left as they are
const WORDS = [
  [/^unreachable$/, "unreachable"],
  [/^(divide|remainder) by zero$/, "integer divide by zero"],
  [/^divide result unrepresentable$/, "integer overflow"],
  [/^float unrepresentable in integer range$/, "invalid conversion to integer"],
  [
    /^memory access out of bounds$|data segment \d+ is out of bounds/,
    "out of bounds memory access",
  ],
  [
    /table index is out of bounds$|^table (index|access) out of bounds$|element segment \d+ is out of bounds/,
    "out of bounds table access",
  ],
  [/^array element access out of bounds$/, "out of bounds array access"],
  [/^dereferencing a null pointer$/, "null reference"],
  [
    /^illegal cast$|^type incompatibility when transforming from\/to JS$/,
    "cast failure",
  ],
  [/^operation does not support unaligned accesses$/, "unaligned atomic"],
  [/^requested new array is too large$/, "GC heap out of memory"],
  [/^Maximum call stack size exceeded$/, "call stack exhausted"],
];
export const words = (e) => {
  if (e instanceof WebAssembly.Exception) return "uncaught exception";
  const s = String(e?.message ?? e);
  const link =
    e instanceof WebAssembly.LinkError && /Import #\d+ "(.*)" "(.*)": /.exec(s);
  if (link) return `incompatible import type for \`${link[1]}::${link[2]}\``;
  const w = WORDS.find(([r]) => r.test(s));
  return w ? `wasm trap: ${w[1]}` : s;
};

// a func that traps. Wasm can't catch a trap, so proc_exit uses it to end the program
const trap = new WebAssembly.Instance(
  new WebAssembly.Module(
    new Uint8Array([
      0, 97, 115, 109, 1, 0, 0, 0, 1, 4, 1, 96, 0, 0, 3, 2, 1, 0, 7, 5, 1, 1,
      116, 0, 0, 10, 5, 1, 3, 0, 0, 11,
    ]),
  ),
).exports.t;

// ms as ns, to the microsecond
const ns = (ms) => BigInt(Math.round(ms * 1000)) * 1000n;

const clock = (id) =>
  (id === 0 ? performance.timeOrigin : 0) + performance.now();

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
    if (i === t)
      return b.subarray(at, r.at()).some((c) => c === 0x63 || c === 0x64)
        ? null
        : String(b.subarray(at, r.at()));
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
  return new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(m)), {
    "": { "": f },
  }).exports[""];
}
// ---- system calls

// the most bytes one read or write takes; the count it gives says how far it got
const MAXREAD = 1 << 20;
const MAXWRITE = 1 << 28;
// how large a buffer starts, & what's still kept for the next call. It has room for the longest read
const SMALL = 1 << 16;
const KEEP = MAXREAD + SMALL;

// ns since 1970 of clock 1's start in this thread
const origin = BigInt(Math.round(performance.timeOrigin * 1000)) * 1000n;

let post, ctl, calls;
// CPU time of the program before this one, when that ended with exec
let spent;

// The buffer for calls: as bytes, i32s & its args. sent is the last one the kernel was given, & kept the one for the next call
let b8, b32, args64, sent, kept;
function use(b) {
  if (b8?.buffer === b) return;
  b8 = new Uint8Array(b);
  b32 = new Int32Array(b);
  args64 = new BigInt64Array(b, 0, FIXED / 8);
}
// makes one with room for n bytes, with what the first at bytes of this one are
function grow(n, at) {
  const old = b8.subarray(0, at);
  n = n <= KEEP ? KEEP : (n + 7) & ~7;
  use(new SharedArrayBuffer(n));
  b8.set(old);
  if (n === KEEP) kept = b8.buffer;
}

// Gets messages from the kernel: first ctl & os's calls, then a program for each run
export function message(m, send) {
  if (!m.ctl) {
    run(m);
    return;
  }
  post = send;
  ({ ctl, calls } = m);
  kept = new SharedArrayBuffer(SMALL);
}

function run({ module, wasm, args, env, pid, exec }) {
  let mem;
  let status = null;
  // what became of it, when os says it's GONE or EXEC
  let over = 0;
  // modules, errors & instances made with waxos calls. Handle h is objs[h - 1]
  const objs = [];
  // the bytes modules & instances were made from
  const code = new WeakMap();
  const t0 = performance.now();
  // ms spent in calls. The kernel knows how much of that was CPU time
  let idle = 0;
  const before = exec ? spent : 0;
  // CPU time in ns
  const user = () => before + Math.max(0, performance.now() - t0 - idle) * 1e6;

  // Has the kernel do m, & sleeps until it's done. Gives the state
  const ask = (m) => {
    m.user = user();
    const t = performance.now();
    Atomics.store(ctl, STATE, WAIT);
    post(m);
    let state;
    while ((state = Atomics.load(ctl, STATE)) === WAIT)
      Atomics.wait(ctl, STATE, WAIT);
    idle += performance.now() - t;
    return state;
  };

  // the program's memory, which is another buffer once it grew
  let buf, m8, view;
  const see = () => {
    if (mem.buffer === buf) return;
    buf = mem.buffer;
    m8 = new Uint8Array(buf);
    view = new DataView(buf);
  };
  // traps when n bytes at p aren't all in memory
  const within = (p, n) => {
    if ((p >>> 0) + (n >>> 0) > mem.buffer.byteLength)
      throw new WebAssembly.RuntimeError("out of bounds memory access");
  };
  const get = (p, n) => {
    p >>>= 0;
    n >>>= 0;
    // slice would cut it short
    within(p, n);
    see();
    return m8.slice(p, p + n);
  };
  const str = (p, n) => text(get(p, n));
  const put = (p, b) => (see(), m8.set(b, p >>> 0));
  const put32 = (p, v) => (see(), view.setUint32(p >>> 0, v, true));
  const put64 = (p, v) => (see(), view.setBigUint64(p >>> 0, BigInt(v), true));

  // The func for os's call op. Puts its args & what they point to in the buffer, asks for it, & copies back what os wrote
  const func = (kinds, op) => {
    const words = kinds.map((k) => (k.length > 1 ? +k.slice(1) : 0));
    return (...x) => {
      see();
      use(kept);
      // where the next one of a fixed size goes, & the next other
      let fixed = FIXED;
      let at = DATA;
      // see call in kernel.js
      const m = {
        op,
        size: 0,
        all: 0,
        ptrs: 0,
        data: 0,
        len: 0,
        count: 0,
        unit: 1,
      };
      const room = (n) => {
        const p = at;
        if (p + n > b8.length) grow(p + n, p);
        at = (p + n + 7) & ~7;
        return p;
      };
      const word = (n) => {
        const p = fixed;
        fixed += (n + 7) & ~7;
        return p;
      };
      const bring = (p, n, to) => {
        if (n) b8.set(m8.subarray(p >>> 0, (p >>> 0) + (n >>> 0)), to);
        return to;
      };
      // for what os writes, which has to come last
      const last = (n) => {
        m.size = at;
        return room(n);
      };
      // where each arg is in the buffer
      const to = [];
      const set = (k, v) => {
        b32[2 * k] = v;
      };
      const ptr = (k, p) => {
        to[k] = p;
        m.ptrs |= 1 << k;
        set(k, p);
      };
      // i is the arg, which is also its slot
      let i = 0;
      let list, total, fill;
      try {
        for (let k = 0; k < kinds.length; k++) {
          const kind = kinds[k][0];
          const p = x[i];
          const n = x[i + 1];
          if (kind === "i") set(i++, p);
          else if (kind === "I") args64[i++] = p;
          else if (kind === "s" || (kind === "e" && n !== -1)) {
            within(p, n);
            ptr(i++, bring(p, n, room(n >>> 0)));
            set(i++, n);
          } else if (kind === "e") {
            set(i++, 0);
            set(i++, -1);
          } else if (kind === "b") {
            const most = Math.min(n >>> 0, MAXREAD);
            ptr(i++, last(most));
            set(i++, most);
          } else if (kind === "f") {
            if (n < 0 || n > 1024) return EINVAL;
            within(p, n * 8);
            ptr(i++, bring(p, n * 8, room(n * 8)));
            set(i++, n);
          } else if (kind === "r" || kind === "w") {
            // os only gets how many bytes that is, & copies them itself
            if (n < 0) return EINVAL;
            within(p, n * 8);
            list = [];
            total = 0;
            for (let j = 0, a = p >>> 0; j < n; j++, a += 8) {
              const q = view.getUint32(a, true);
              const len = view.getUint32(a + 4, true);
              within(q, len);
              list.push([q, len]);
              total += len;
            }
            total = Math.min(total, kind === "r" ? MAXREAD : MAXWRITE);
            fill = kind === "w";
            set(i++, total);
            set(i++, 0);
          } else if (kind === "p") {
            const count = x[i + 2] >>> 0;
            if (!count || count > MAXREAD / 48) return EINVAL;
            within(p, count * 48);
            const subs = bring(p, count * 48, room(count * 48));
            const v = new DataView(b8.buffer, subs, count * 48);
            // os has another clock 1
            for (let j = 0; j < count * 48; j += 48) {
              if (
                !v.getUint8(j + 8) &&
                v.getInt32(j + 16, true) > 0 &&
                v.getUint16(j + 40, true) & 1
              )
                v.setBigUint64(
                  j + 24,
                  v.getBigUint64(j + 24, true) + origin,
                  true,
                );
            }
            ptr(i++, subs);
            ptr(i++, last(count * 32));
            set(i++, count);
            m.unit = 32;
          } else {
            const n = words[k] * 4;
            const q = word(n);
            if (kind !== "o") within(p, n);
            if (kind === "<" || kind === "=") bring(p, n, q);
            ptr(i++, q);
          }
        }
        m.all = at;
        m.size ||= at;
        if (list) {
          m.data = room(total);
          m.len = total;
          let done = 0;
          if (fill)
            for (const [q, len] of list) {
              const c = Math.min(len, total - done);
              bring(q, c, m.data + done);
              done += c;
            }
        }
      } catch (e) {
        // no room for that much
        if (e instanceof RangeError) return ENOMEM;
        throw e;
      }
      // for these a last >1 says how many
      if (kinds.some((k) => k === "r" || k === "p")) m.count = to[x.length - 1];
      if (b8.buffer !== sent) m.buf = sent = b8.buffer;
      const state = ask(m);
      if (state !== DONE) {
        over = state;
        status = 0;
        trap();
      }
      const r = ctl[RES];
      if (r) return r;
      const used = ctl[USED];
      i = 0;
      const back = (p, from, n) => {
        within(p, n);
        if (n) m8.set(b8.subarray(from, from + n), p >>> 0);
      };
      const count = m.count && b32[m.count / 4];
      for (let k = 0; k < kinds.length; k++) {
        const kind = kinds[k][0];
        if (kind === ">" || kind === "=") back(x[i], to[i], words[k] * 4);
        else if (kind === "o" || kind === "b") back(x[i], to[i], used);
        else if (kind === "p") back(x[i + 1], to[i + 1], count * 32);
        else if (kind === "r") {
          let from = m.data;
          let left = count;
          for (const [q, len] of list) {
            const c = Math.min(len, left);
            back(q, from, c);
            from += c;
            left -= c;
          }
        }
        i += kind === "p" ? 3 : "sebfrw".includes(kind) ? 2 : 1;
      }
      return 0;
    };
  };
  const os = { w: {}, x: {} };
  for (const [op, [mod, name, kinds]] of calls.entries())
    os[mod][name] = func(kinds, op);

  // lists of strings as args_get & environ_get give them: pointers, then the text
  const strings = (list, ptrs, buf) => {
    for (const [i, s] of list.entries()) {
      put32(ptrs + 4 * i, buf);
      put(buf, bytes(s + "\0"));
      buf += s.length + 1;
    }
    return 0;
  };
  const sizes = (list, count, size) => {
    put32(count, list.length);
    put32(
      size,
      list.reduce((n, s) => n + s.length + 1, 0),
    );
    return 0;
  };

  const wasi = {
    ...os.w,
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
    random_get: (p, n) => {
      put(p, random(new Uint8Array(n >>> 0)));
      return 0;
    },
  };

  // keeps o, giving its handle. An error's handle is given as less than 0
  const keep = (o, bad) => {
    let i = objs.indexOf(null);
    if (i < 0) i = objs.length;
    objs[i] = o;
    return bad ? -(i + 1) : i + 1;
  };
  const instance = (h) =>
    objs[h - 1] instanceof WebAssembly.Instance ? objs[h - 1] : null;
  const memory = (h) =>
    Object.values(instance(h)?.exports ?? {}).find(
      (e) => e instanceof WebAssembly.Memory,
    );

  const waxos = {
    ...os.x,
    fork: () => ENOTSUP,
    thread_new: () => ENOTSUP,
    thread_wait: () => ENOTSUP,
    thread_wake: () => 0,
    thread_exit: () => wasi.proc_exit(0),
    getpid: () => pid,
    cores: () => navigator.hardwareConcurrency,
    sigtake: () => (Atomics.load(ctl, SIG) ? os.x.sigtake() : 0),
    // as with timer
    sigwait: (set, until, res) =>
      os.x.sigwait(set, until > 0n ? until + origin : until, res),
    // os has another clock 1
    timer: (id, n, at, every, res) =>
      os.x.timer(id, n, at > 0n ? at + origin : at, every, res),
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
      if (typeof e !== "string") return 0;
      const b = new TextEncoder().encode(e);
      put(p, b.subarray(0, Math.max(0, n)));
      return b.length;
    },
    // with like not null & of another type, it's a func of like's type that calls the export
    export_func: (h, p, n, like) => {
      const f = instance(h)?.exports[str(p, n)];
      if (typeof f !== "function") return null;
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
      if (from + n > m.buffer.byteLength || to + n > mem.buffer.byteLength)
        return EFAULT;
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
  };

  const math = { fmod: (a, b) => a % b };
  for (const f of [
    "sin",
    "cos",
    "tan",
    "asin",
    "acos",
    "atan",
    "atan2",
    "exp",
    "log",
    "pow",
  ])
    math[f] = Math[f];

  // Makes an instance of m. Imports from the system's modules are the system's, rt.* are rt's exports,
  // & the rest are from's. With no rt, rt.* are from's too. __memory_base & __table_base are base & tbase
  const link = (m, rt, from, base = 0, tbase = 0) => {
    let me;
    const i32 = (n) => new WebAssembly.Global({ value: "i32" }, n);
    const bases = { __memory_base: i32(base), __table_base: i32(tbase) };
    const system = {
      wasi_snapshot_preview1: wasi,
      math,
      waxos: {
        ...waxos,
        instantiate: (h, r, base, tbase) => {
          const mod = objs[h - 1];
          if (!(mod instanceof WebAssembly.Module))
            return keep("not a module", true);
          if (r && !instance(r)) return keep("rt is not an instance", true);
          try {
            const i = link(mod, instance(r), me, base, tbase);
            code.set(i, code.get(mod));
            return keep(i);
          } catch (e) {
            if (status !== null) throw e;
            return keep(words(e), true);
          }
        },
      },
    };
    const build = (wrap) => {
      const imports = {};
      for (const { module: a, name, kind } of WebAssembly.Module.imports(m)) {
        const own = SYSTEM.includes(a);
        let e = own
          ? system[a][name]
          : (bases[name] ?? (rt && a === "rt" ? rt : from)?.exports[name]);
        if (e === undefined) throw new Error(`no import ${a}.${name}`);
        if (wrap && !own && kind === "function") {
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
      post({ say: new TextEncoder().encode(`${args[0]}: ${words(e)}\n`) });
      status = 1;
    }
  }
  if (over === EXEC) spent = user();
  else if (over !== GONE) ask({ exit: status });
}
