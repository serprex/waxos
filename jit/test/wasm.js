#!/usr/bin/env node
// Tries the compiler from wasm to wasm, jit/wasm/, with just enough of a runtime to run one module. See kernel/run.wa for the real one
//   wasm.js run JIT.wasm FILE.wasm ARG ..     runs a program with the few WASI calls wa needs. TIMES=1 says how long each part took
//   wasm.js v8 JIT.wasm FILE.wasm ARG ..      the same, but V8 runs it by itself
//   wasm.js spec JIT.wasm FILE.json ..        the spec's tests, as wasm-tools json-from-wast gives them. Modules that import others' are left out
//   wasm.js same JIT.wasm FILE.wasm ..       the funcs f0, f1 & on, or h0, h1 & on, of modules of gc.awk, arrays.awk & vectors.awk have
//                                              to do what they do in V8. Where there's a FILE.plain next to one V8 runs that, see vectors.awk
//   wasm.js out JIT.wasm FILE.wasm            writes the first piece it makes to stdout
// JIT.wasm is made from jit/wasm/engine.wa. PIECE=N has pieces of N bytes of wasm at most, 1 being a func each
// HEAP=N has room for N MiB of structs & arrays, 64 if it isn't given. Nothing is collected, so gc.awk's need 1000
// TICKS=N has it leave each Nth time it could, 1 being always
import fs from "node:fs";
import path from "node:path";

const [what, jitfile, ...rest] = process.argv.slice(2);
const jit = new WebAssembly.Module(fs.readFileSync(jitfile));
const often = process.env.TICKS;

// Func 0 of the table. Here nothing is past memory's end, so it always gives 0
const nothing = new WebAssembly.Instance(
  new WebAssembly.Module(
    Buffer.from(
      "0061736d0100000001090160047f7e7f7f017f030201000705010166" +
        "00000a0601040041000b",
      "hex",
    ),
  ),
).exports.f;

// What the runtime & compiled code share, as jit/x86/cpu.wa has it. All addresses are in one memory
const X = {
  CODE: 0,
  STACK: 8,
  END: 16,
  FEND: 24,
  FTOP: 32,
  FUNCS: 48,
  GSLOTS: 56,
  INSTS: 64,
  TICKS: 72,
  SEEN: 80,
  TABLES: 88,
  MEMS: 96,
  PLACE: 104,
  FRAME: 108,
  INST: 112,
  A0: 120,
  A1: 128,
  A2: 136,
  HEAP: 40,
  FREE: 144,
  TYPES: 152,
};
const I = {
  MEM: 8,
  LEN: 16,
  TYPES: 24,
  FUNCS: 32,
  TABLES: 40,
  MEMS: 48,
  GSLOT: 56,
  GLOBALS: 72,
  SHARED: 112,
};
const [RETURN, HOST, TICK, STACK, MEMORY, TRAP, HELP] = [1, 2, 3, 4, 5, 6, 8];
// what help is for, as jit.wa has it
const [
  MEMINIT,
  DATADROP,
  MEMCOPY,
  ,
  TABINIT,
  ELEMDROP,
  TABCOPY,
  ,
  TABFILL,
  ARRNEW,
  ARRZERO,
  ARRFIXED,
  ARRDATA,
  ARRELEM,
  ARRFILL,
  ARRCOPY,
  INITDATA,
  INITELEM,
  NEWSTRUCT,
  THROW,
  THROWREF,
  TABGROW,
  NOTIFY,
  MWAIT,
] = Array(24).keys();
const TRAPS = [
  "unreachable",
  "integer divide by zero",
  "integer overflow",
  "invalid conversion to integer",
  "out of bounds memory access",
  "out of bounds table access",
  "out of bounds array access",
  "undefined element",
  "uninitialized element",
  "indirect call type mismatch",
  "null reference",
  "null i31 reference",
  "cast failure",
  "unaligned atomic",
];
const O = {
  CODE: 0,
  TYPES: 8,
  IMPORTS: 16,
  FUNCS: 24,
  TABLES: 32,
  MEMS: 40,
  GLOBALS: 48,
  EXPORTS: 56,
  ELEMS: 64,
  DATAS: 72,
  SCOPES: 80,
  START: 88,
  TAGS: 112,
  TINITS: 120,
};
const CTX = 0x1000;
const TICKED = 0x1200;
const INSTS = 0x1400;
const FREE = 0x1800;
const CELLS = [
  1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 56, 64, 80,
  96, 112, 128, 160, 192,
];
// types in Core start with 2 that no module has
const OWN = 2;
const BASE = 16;
const SLOTS = 1 << 18;
const FRAMES = 1 << 16;
// pages that a memory after the first can grow by
const SPARE = 256;

class Trap extends Error {}
class Thrown extends Error {}
class Exit extends Error {}
class Undone extends Error {}

// Compiles b. Gives how to read what came of it
function compile(b) {
  const pieces = [];
  const kept = [];
  const x = new WebAssembly.Instance(jit, {
    jit: {
      piece(at, n, p, np) {
        pieces.push(bytes(at, n));
        kept.push(bytes(p, np));
        return 1;
      },
    },
  }).exports;
  if (process.env.PIECE) x.piecemost.value = +process.env.PIECE;
  const bytes = (a, n) => new Uint8Array(x.memory.buffer, a, n).slice();
  let out;
  try {
    const at = x.room(b.length);
    new Uint8Array(x.memory.buffer).set(b, at);
    out = x.make(at, b.length, BASE, 0, 0);
    if (!out) throw new Error("bad");
  } catch (e) {
    const m = new Uint8Array(x.memory.buffer);
    const why = x.err.value
      ? Buffer.from(
          m.subarray(x.err.value, m.indexOf(0, x.err.value)),
        ).toString()
      : e.message;
    if (x.bad.value === 2) throw new Undone(why);
    throw new Error(`refused: ${why}, at ${x.at.value}`);
  }
  const d = new DataView(x.memory.buffer);
  const u = (a) => d.getUint32(a, true);
  return {
    u,
    bytes,
    x,
    out,
    u16: (a) => d.getUint16(a, true),
    str: (a, n) => Buffer.from(bytes(a, n)).toString(),
    pieces,
    kept: Buffer.concat(kept),
    start: u(out + O.START) ? u(out + O.START + 4) : -1,
    // the addresses of a kind's items
    list: (k, size) =>
      Array.from({ length: u(out + k) }, (_, i) => u(out + k + 4) + i * size),
  };
}

const REF = 0x8000;
const [I32, I64, F32, F64] = [0x7f, 0x7e, 0x7d, 0x7c];
const V128 = 0x7b;
const wide = (t) => t === I64 || t === F64;
// log2 of a field's size
const sizelog = (t) =>
  ({ 0x78: 0, 0x77: 1, [I64]: 3, [F64]: 3, [V128]: 4 })[t] ?? 2;
const width = (t) => (t === V128 ? 2 : 1);

class Program {
  // host(module, name) gives a func for an import, or what a global has in its slot
  constructor(b, host) {
    const t0 = performance.now();
    const c = compile(b);
    this.compiled = performance.now() - t0;
    const { u } = c;
    this.c = c;
    const mems = c.list(O.MEMS, 12);
    const funcs = c.list(O.FUNCS, 16);
    const tables = c.list(O.TABLES, 16);
    const globals = c.list(O.GLOBALS, 12);
    const types = c.list(O.TYPES, 40);
    this.types = types;
    this.funcs = funcs;
    let top = 0x2000;
    const take = (n) => {
      const a = top;
      top = Math.ceil((top + n) / 64) * 64;
      return a;
    };
    this.mems = mems.map((m) => ({
      pages: u(m),
      shared: u(m + 4) & 2,
      max: u(m + 4) & 1 ? u(m + 8) : 65536,
    }));
    const pages = this.mems[0]?.pages ?? 0;
    const at = {
      code: take(BASE + c.kept.length + 64),
      stack: take(SLOTS * 8),
      frames: take(FRAMES * 12),
      funcs: take(funcs.length * 12),
      slots: take(globals.length * 16),
      tabs: take(tables.length * 16),
      mems: take(mems.length * 16),
      recs: take(mems.length * 16),
      itypes: take(types.length * 4),
      ifuncs: take(funcs.length * 4),
      itabs: take(tables.length * 4),
      imems: take(mems.length * 4),
      igslot: take(globals.length * 4),
      casts: take((types.length + OWN) * 16),
    };
    // room to grow, if it can
    this.most = tables.map((t) =>
      c.x.extra.value
        ? Math.min(u(t + 8) & 1 ? u(t + 12) : 1 << 20, u(t + 4) + (1 << 17))
        : u(t + 4),
    );
    const items = this.most.map((n) => take(Math.min(n, 1 << 20) * 4));
    this.items = items;
    const supers = types.map((t) => {
      const l = [];
      for (
        let i = this.same(types.indexOf(t));
        i >= 0;
        i = u(types[i] + 20) ? this.same(u(types[i] + 20) - 1) : -1
      )
        l.unshift(i + OWN);
      return [take(l.length * 4), l];
    });
    at.heap = take(
      c.x.extra.value ? (process.env.HEAP ?? 64) * 1048576 : 65536,
    );
    this.heapend = top;
    this.next = at.heap + 16;
    this.at = at;
    // the first is last, as only what's there can grow
    top = Math.ceil(top / 65536) * 65536;
    this.mems.forEach((m, i) => {
      if (!i) return;
      m.max = Math.min(m.max, m.pages + SPARE);
      m.at = take(m.max * 65536);
    });
    this.mem = top;
    if (mems.length) this.mems[0].at = top;
    this.memory = new WebAssembly.Memory({ initial: this.mem / 65536 + pages });
    this.see();
    this.u8.set(c.kept, at.code + BASE);
    const big = (a, v) =>
      this.d.setBigUint64(a, BigInt.asUintN(64, BigInt(v)), true);
    this.big = big;
    const w = (a, v) => this.d.setUint32(a, v, true);
    big(CTX + X.CODE, at.code);
    big(CTX + X.STACK, at.stack);
    big(CTX + X.END, at.stack + SLOTS * 8);
    big(CTX + X.FEND, at.frames + (FRAMES - 2) * 12);
    big(CTX + X.FUNCS, at.funcs);
    big(CTX + X.GSLOTS, at.slots);
    big(CTX + X.INSTS, INSTS);
    big(CTX + X.TICKS, TICKED);
    this.count();
    big(CTX + X.TABLES, at.tabs);
    big(CTX + X.MEMS, at.mems);
    big(CTX + X.HEAP, at.heap);
    big(CTX + X.FREE, FREE);
    big(CTX + X.TYPES, at.casts);
    w(at.casts + 16 + 12, 3);
    supers.forEach(([a, l], i) => {
      const p = at.casts + 16 * (i + OWN);
      big(p, a);
      w(p + 8, l.length);
      w(p + 12, u(types[i] + 16));
      l.forEach((v, k) => w(a + 4 * k, v));
    });
    const lists = {
      TYPES: at.itypes,
      FUNCS: at.ifuncs,
      TABLES: at.itabs,
      MEMS: at.imems,
      GSLOT: at.igslot,
    };
    for (const k in lists) big(INSTS + I[k], lists[k]);
    mems.forEach((_, i) => {
      w(at.imems + 4 * i, i);
      this.sized(i, this.mems[i].pages);
    });
    types.forEach((t, i) => w(at.itypes + 4 * i, u(t + 28) + OWN));
    tables.forEach((t, i) => {
      w(at.itabs + 4 * i, i);
      big(at.tabs + 16 * i, items[i]);
      big(at.tabs + 16 * i + 8, u(t + 4));
    });
    const imports = c
      .list(O.IMPORTS, 24)
      .map((a) => [
        c.str(u(a), u(a + 4)),
        c.str(u(a + 8), u(a + 12)),
        u(a + 16),
        u(a + 20),
      ]);
    // which slot each global is in, as a v128 has two
    let next = 0;
    this.gat = globals.map((g) => (next += width(u(g))) - width(u(g)));
    const own = imports.filter((m) => m[2] === 3).length;
    big(INSTS + I.GLOBALS, at.slots + 8 * (this.gat[own] ?? next));
    this.hosts = [];
    for (const [mod, name, kind, i] of imports) {
      const h = host(mod, name, kind);
      if (h === undefined) throw new Undone(`import ${mod}.${name}`);
      if (kind === 0) this.hosts[i] = h;
      if (kind === 3) big(at.slots + 8 * this.gat[i], h);
    }
    funcs.forEach((f, i) => {
      w(at.ifuncs + 4 * i, i);
      w(at.funcs + 12 * i, this.same(u(f)) + OWN);
      w(at.funcs + 12 * i + 4, this.hosts[i] ? -1 : 0);
      w(at.funcs + 12 * i + 8, this.hosts[i] ? i : u(f + 4));
    });
    const t1 = performance.now();
    if (c.pieces.length) {
      this.table = new WebAssembly.Table({
        element: "anyfunc",
        initial: BASE / 16 + funcs.length,
      });
      this.table.set(0, nothing);
      for (const code of c.pieces)
        new WebAssembly.Instance(new WebAssembly.Module(code), {
          rt: { memory: this.memory, code: this.table },
        });
    }
    this.linked = performance.now() - t1;
    globals.forEach((g, i) => {
      w(at.igslot + 4 * i, this.gat[i]);
      if (i >= own)
        this.put(at.slots + 8 * this.gat[i], [u(g)], [this.init(u(g + 8))]);
    });
    for (const a of c.list(O.TINITS, 8))
      this.fill(u(a), 0, Number(this.init(u(a + 4))), u(tables[u(a)] + 4));
    const elems = c.list(O.ELEMS, 28);
    this.elems = elems.map((e) => {
      if (u(e) === 2) return [];
      let p = u(e + 20);
      return Array.from({ length: u(e + 12) }, () => {
        let v;
        if (u(e + 16)) [v, p] = this.expr(p);
        else {
          [v, p] = this.leb(p);
          v += 1n;
        }
        return Number(v);
      });
    });
    // an offset, for what has these flags in its limits
    const offset = (p, flags) =>
      Number(BigInt.asUintN(flags & 4 ? 64 : 32, this.init(p)));
    elems.forEach((e, i) => {
      if (u(e)) return;
      this.tabinit(i, u(e + 4), offset(u(e + 8), u(tables[u(e + 4)] + 8)), 0, u(e + 12));
      this.elems[i] = [];
    });
    const datas = c.list(O.DATAS, 16);
    this.datas = datas.map((a) => c.bytes(u(a + 8), u(a + 12)));
    datas.forEach((a, i) => {
      if (u(a) & 1) return;
      this.meminit(i, u(a) >>> 1, offset(u(a + 4), u(mems[u(a) >>> 1] + 4)), 0, u(a + 12));
      this.datas[i] = new Uint8Array(0);
    });
    this.exports = new Map(
      c
        .list(O.EXPORTS, 16)
        .map((a) => [c.str(u(a), u(a + 4)), [u(a + 8), u(a + 12)]]),
    );
    if (c.start >= 0) this.call(c.start, []);
  }
  // values in slots from a on. A v128 is 128 bits of one BigInt
  put(a, types, values) {
    types.forEach((t, k) => {
      this.big(a, BigInt(values[k]));
      if (t === V128) this.big(a + 8, BigInt(values[k]) >> 64n);
      a += 8 * width(t);
    });
  }
  get(a, types) {
    return types.map((t) => {
      const v =
        this.d.getBigUint64(a, true) |
        (t === V128 ? this.d.getBigUint64(a + 8, true) << 64n : 0n);
      a += 8 * width(t);
      return v;
    });
  }
  global(i) {
    return this.get(this.at.slots + 8 * this.gat[i], [
      this.c.u(this.c.list(O.GLOBALS, 12)[i]),
    ]);
  }
  same(i) {
    return this.c.u(this.types[i] + 28);
  }

  // it goes on at the place it left, which counts again
  count() {
    this.d.setUint32(TICKED + 8, often ? +often + 1 : 1 << 18, true);
  }

  // ---- memory & tables

  // where n bytes from a on are in memory k
  bytes(k, a, n) {
    if (a + n > this.mems[k].pages * 65536) throw new Trap(TRAPS[4]);
    return this.mems[k].at + a;
  }
  meminit(i, k, to, from, n) {
    const a = this.bytes(k, to, n);
    if (from + n > this.datas[i].length) throw new Trap(TRAPS[4]);
    this.u8.set(this.datas[i].subarray(from, from + n), a);
  }
  // where n items from i on are in table k
  tab(k, i, n) {
    if (i + n > this.d.getUint32(this.at.tabs + 16 * k + 8, true))
      throw new Trap(TRAPS[5]);
    return this.items[k] + 4 * i;
  }
  fill(k, i, v, n) {
    const a = this.tab(k, i, n);
    for (let j = 0; j < n; j++) this.d.setUint32(a + 4 * j, v, true);
  }
  tabinit(i, k, to, from, n) {
    const a = this.tab(k, to, n);
    if (from + n > this.elems[i].length) throw new Trap(TRAPS[5]);
    for (let j = 0; j < n; j++)
      this.d.setUint32(a + 4 * j, this.elems[i][from + j], true);
  }

  // ---- structs & arrays

  // the type, whose fields are [type, where]
  kind(i) {
    const { u, u16 } = this.c;
    const t = this.types[i];
    return {
      size: u(t + 8),
      fields: Array.from({ length: u(t) }, (_, k) => [
        u16(u(t + 12) + 8 * k),
        u(u(t + 12) + 8 * k + 4),
      ]),
    };
  }
  obj(r) {
    return this.at.heap + 4 * r;
  }
  // room for n bytes, all 0. Small ones leave more of that size for compiled code to take, with junk in them
  alloc(ty, n, len) {
    const c = CELLS.findIndex((w) => w * 8 >= n);
    const size = c < 0 ? (n + 7) & ~7 : CELLS[c] * 8;
    if (this.next + size > this.heapend)
      throw new Trap("GC heap out of memory");
    const a = this.next;
    this.next += size;
    const free = FREE + 4 * c;
    if (c >= 0 && !this.d.getUint32(free, true)) {
      for (
        let k = 0;
        k < 40 && this.next + size <= this.heapend;
        k++, this.next += size
      ) {
        this.u8.fill(0xdb, this.next, this.next + size);
        this.d.setUint32(this.next, 0, true);
        this.d.setUint32(this.next + 4, this.d.getUint32(free, true), true);
        this.d.setUint32(free, (this.next - this.at.heap) / 4, true);
      }
    }
    this.d.setUint32(a, ty, true);
    this.d.setUint32(a + 4, len, true);
    return (a - this.at.heap) / 4;
  }
  // a field from a slot at s
  set(a, t, s) {
    const log = sizelog(t);
    this.u8.copyWithin(a, s, s + (1 << log));
  }
  newstruct(i, s) {
    const { size, fields } = this.kind(i);
    const r = this.alloc(this.same(i) + OWN, size, 0);
    if (s !== undefined)
      for (const [t, at] of fields) {
        this.set(this.obj(r) + at, t, s);
        s += 8 * width(t);
      }
    return r;
  }
  itemlog(i) {
    return sizelog(this.kind(i).fields[0][0]);
  }
  newarray(i, n) {
    if (n * (1 << this.itemlog(i)) > 0x7ffffff0)
      throw new Trap("GC heap out of memory");
    return this.alloc(this.same(i) + OWN, 8 + n * (1 << this.itemlog(i)), n);
  }
  // where n items from i on are in array r
  array(r, i, n, log) {
    if (!r) throw new Trap(TRAPS[10]);
    if (i + n > this.d.getUint32(this.obj(r) + 4, true))
      throw new Trap(TRAPS[6]);
    return this.obj(r) + 8 + i * (1 << log);
  }
  // items from a segment. It says so when they aren't there
  segment(i, from, n, log, elem) {
    if (elem) {
      if (from + n > this.elems[i].length) throw new Trap(TRAPS[5]);
      return new Uint8Array(
        Uint32Array.from(this.elems[i].slice(from, from + n)).buffer,
      );
    }
    if (from + n * (1 << log) > this.datas[i].length) throw new Trap(TRAPS[4]);
    return this.datas[i].subarray(from, from + n * (1 << log));
  }
  // The ops that are left to us. Args are in slots, & what's made goes in the first
  help() {
    const x = (o) => this.d.getUint32(CTX + o, true);
    const op = x(X.A0) & 0xffff;
    const flag = x(X.A0) >>> 16;
    const [i, j] = [x(X.A1), x(X.A1 + 4)];
    const s = this.at.stack + 8 * (x(X.FRAME) + x(X.A0 + 4));
    const arg = (k) => this.d.getUint32(s + 8 * k, true);
    const give = (v) => this.big(s, v);
    switch (op) {
      case MEMINIT:
        return this.meminit(i, j, arg(0), arg(1), arg(2));
      case MEMCOPY: {
        const to = this.bytes(i, arg(0), arg(2));
        const from = this.bytes(j, arg(1), arg(2));
        this.u8.copyWithin(to, from, from + arg(2));
        return;
      }
      case DATADROP:
        this.datas[i] = new Uint8Array(0);
        return;
      case TABINIT:
        return this.tabinit(i, j, arg(0), arg(1), arg(2));
      case ELEMDROP:
        this.elems[i] = [];
        return;
      case TABCOPY: {
        const [to, from] = [
          this.tab(i, arg(0), arg(2)),
          this.tab(j, arg(1), arg(2)),
        ];
        this.u8.copyWithin(to, from, from + 4 * arg(2));
        return;
      }
      case TABFILL:
        return this.fill(i, arg(0), arg(1), arg(2));
      case TABGROW: {
        const p = this.at.tabs + 16 * i + 8;
        const n = this.d.getUint32(p, true);
        if (n + arg(1) > this.most[i]) return give(0xffffffff);
        this.d.setUint32(p, n + arg(1), true);
        this.fill(i, n, arg(0), arg(1));
        return give(n);
      }
      case NOTIFY: {
        const a = arg(0) + i;
        if (a % 4) throw new Trap(TRAPS[13]);
        this.bytes(j, a, 4);
        return give(0); // nothing can wait
      }
      case MWAIT: {
        const n = j & 1 ? 8 : 4;
        const a = arg(0) + i;
        if (!this.mems[j >>> 1].shared)
          throw new Trap("expected shared memory");
        if (a % n) throw new Trap(TRAPS[13]);
        const at = this.bytes(j >>> 1, a, n);
        for (let k = 0; k < n; k++)
          if (this.u8[at + k] !== this.u8[s + 8 + k]) return give(1);
        if (this.d.getBigInt64(s + 16, true) < 0n)
          throw new Error("nothing would wake it");
        return give(2);
      }
      case NEWSTRUCT:
        return give(this.newstruct(i, flag ? undefined : s));
      case THROW: {
        // its tag, then its args as they are in slots
        const n = this.fromtag(i).reduce((a, t) => a + width(t), 0);
        const r = this.alloc(1, 16 + 8 * n, 0);
        this.d.setUint32(this.obj(r) + 8, i, true);
        this.u8.copyWithin(this.obj(r) + 16, s, s + 8 * n);
        return this.unwind(r);
      }
      case THROWREF:
        if (!arg(0)) throw new Trap(TRAPS[10]);
        return this.unwind(arg(0));
    }
    const [t] = this.kind(i).fields[0];
    const log = sizelog(t);
    const fill = (a, from, n, by) => {
      for (let k = 0; k < n; k++)
        this.set(a + k * (1 << log), t, from + by * k);
    };
    switch (op) {
      case ARRNEW: {
        const n = arg(width(t));
        const r = this.newarray(i, n);
        fill(this.obj(r) + 8, s, n, 0);
        return give(r);
      }
      case ARRZERO:
        return give(this.newarray(i, arg(0)));
      case ARRFIXED: {
        const r = this.newarray(i, j);
        fill(this.obj(r) + 8, s, j, 8 * width(t));
        return give(r);
      }
      case ARRDATA:
      case ARRELEM: {
        const b = this.segment(j, arg(0), arg(1), log, op === ARRELEM);
        const r = this.newarray(i, arg(1));
        this.u8.set(b, this.obj(r) + 8);
        return give(r);
      }
      case INITDATA:
      case INITELEM: {
        const to = this.array(arg(0), arg(1), arg(3), log);
        this.u8.set(this.segment(j, arg(2), arg(3), log, op === INITELEM), to);
        return;
      }
      case ARRFILL: {
        const n = arg(2 + width(t));
        return fill(this.array(arg(0), arg(1), n, log), s + 16, n, 0);
      }
      case ARRCOPY: {
        if (!arg(0) || !arg(2)) throw new Trap(TRAPS[10]);
        const [to, from] = [
          this.array(arg(0), arg(1), arg(4), log),
          this.array(arg(2), arg(3), arg(4), log),
        ];
        this.u8.copyWithin(to, from, from + arg(4) * (1 << log));
        return;
      }
    }
    throw new Error(`help with ${op}`);
  }
  fromtag(i) {
    const { u, u16 } = this.c;
    const t = this.types[u(this.c.list(O.TAGS, 4)[i])];
    return Array.from({ length: u(t) }, (_, k) => u16(u(t + 4) + 2 * k));
  }
  // goes to what catches exception r
  unwind(r) {
    const { u } = this.c;
    const { d, at } = this;
    const tag = d.getUint32(this.obj(r) + 8, true);
    const scopes = u(this.c.out + O.SCOPES + 4);
    for (;;) {
      const place = d.getUint32(CTX + X.PLACE, true);
      if (!place) throw new Thrown("exception");
      for (
        let i = d.getUint32(at.code + (place & 0x7fffffff) - 4, true);
        i !== 0xffffffff;
        i = u(scopes + 16 * i + 8)
      ) {
        if (!u(scopes + 16 * i + 12)) continue;
        const list = at.code + BASE + u(scopes + 16 * i + 12);
        for (let k = 0; k < d.getUint32(list, true); k++) {
          const [want, slot, itself, to] = [0, 4, 8, 12].map((o) =>
            d.getUint32(list + 4 + 16 * k + o, true),
          );
          if (want !== 0xffffffff && want !== tag) continue;
          let s = at.stack + 8 * (d.getUint32(CTX + X.FRAME, true) + slot);
          if (want === tag) {
            const n = 8 * this.fromtag(tag).reduce((a, t) => a + width(t), 0);
            this.u8.copyWithin(s, this.obj(r) + 16, this.obj(r) + 16 + n);
            s += n;
          }
          if (itself) this.big(s, r);
          d.setUint32(CTX + X.PLACE, to, true);
          return;
        }
      }
      const f = d.getUint32(CTX + X.FTOP, true) - 12;
      this.u8.copyWithin(CTX + X.PLACE, f, f + 12);
      this.big(CTX + X.FTOP, f);
    }
  }
  see() {
    this.u8 = new Uint8Array(this.memory.buffer);
    this.d = new DataView(this.memory.buffer);
  }
  // memory i has that many pages now. A shared one has them in a record of its own, & only what compiled code should look at is right
  sized(i, pages) {
    const m = this.mems[i];
    const [item, rec] = [this.at.mems + 16 * i, this.at.recs + 16 * i];
    m.pages = pages;
    if (m.shared) this.big(item, rec);
    if (!i) this.big(INSTS + I.SHARED, m.shared ? rec : item);
    for (const a of m.shared ? [rec] : i ? [item] : [item, INSTS + I.MEM]) {
      this.big(a, m.at);
      this.big(a + 8, pages * 65536);
    }
  }
  leb(p, signed) {
    let v = 0n;
    for (let s = 0n; ; ) {
      const c = BigInt(this.c.bytes(p++, 1)[0]);
      v |= (c & 127n) << s;
      s += 7n;
      if (c < 128n) return [signed && c & 64n ? v - (1n << s) : v, p];
    }
  }
  init(p) {
    return this.expr(p)[0];
  }
  // a constant expression's value, as a slot has it, & where it ends
  expr(p) {
    const s = [];
    for (;;) {
      const c = this.c.bytes(p++, 1)[0];
      let v;
      if (c === 0x0b) return [s.pop(), p];
      if (c === 0x41 || c === 0x42) [v, p] = this.leb(p, true);
      else if (c === 0x43) ((v = BigInt(this.c.u(p))), (p += 4));
      else if (c === 0x44)
        ((v = BigInt(this.c.u(p)) | (BigInt(this.c.u(p + 4)) << 32n)),
          (p += 8));
      else if (c === 0x23) {
        [v, p] = this.leb(p);
        [v] = this.global(Number(v));
      } else if (c === 0xd0) [v, p] = [0n, this.leb(p, true)[1]];
      else if (c === 0xd2) {
        [v, p] = this.leb(p);
        v += 1n;
      } else if (c === 0xfb) {
        let k, i;
        [k, p] = this.leb(p);
        k = Number(k);
        if (k === 26 || k === 27) continue;
        if (k === 28)
          v = ((BigInt.asUintN(32, s.pop()) << 1n) | 1n) & 0xffffffffn;
        else {
          [i, p] = this.leb(p);
          i = Number(i);
          // what it takes goes in slots nothing uses yet
          const slots = this.at.stack;
          const { fields } = this.kind(i);
          const take = (types) =>
            this.put(
              slots,
              types,
              s.splice(s.length - types.length, types.length),
            );
          if (k === 0)
            (take(fields.map((f) => f[0])), (v = this.newstruct(i, slots)));
          else if (k === 1) v = this.newstruct(i);
          else {
            let n;
            if (k === 8) {
              [n, p] = this.leb(p);
              n = Number(n);
              take(Array(n).fill(fields[0][0]));
            } else {
              n = Number(BigInt.asUintN(32, s.pop()));
              if (k === 6) take([fields[0][0]]);
            }
            v = this.newarray(i, n);
            if (k !== 7)
              for (let j = 0; j < n; j++)
                this.set(
                  this.obj(v) + 8 + j * (1 << sizelog(fields[0][0])),
                  fields[0][0],
                  slots + (k === 8 ? 8 * width(fields[0][0]) * j : 0),
                );
          }
          v = BigInt(v);
        }
      } else if (c === 0xfd) {
        v =
          BigInt(this.c.u(p + 1)) |
          (BigInt(this.c.u(p + 5)) << 32n) |
          (BigInt(this.c.u(p + 9)) << 64n) |
          (BigInt(this.c.u(p + 13)) << 96n);
        p += 17;
      } else {
        const [b, a] = [s.pop(), s.pop()];
        v = [a + b, a - b, a * b][(c - 0x6a) % 0x12];
      }
      s.push(v);
    }
  }
  type(i) {
    const { u, u16 } = this.c;
    const t = this.types[u(this.funcs[i])];
    const many = (n, a) => Array.from({ length: n }, (_, k) => u16(a + 2 * k));
    return [many(u(t), u(t + 4)), many(u(t + 8), u(t + 12))];
  }
  // Calls func i with what the slots of its args have. Gives those of its results
  call(i, args) {
    const { d, at } = this;
    this.put(at.stack, this.type(i)[0], args);
    if (this.hosts[i]) this.host(i, at.stack);
    else {
      // the frame of who called it: place 0 is ours
      d.setUint32(at.frames, 0, true);
      this.big(CTX + X.FTOP, at.frames + 12);
      d.setUint32(CTX + X.PLACE, this.c.u(this.funcs[i] + 4), true);
      d.setUint32(CTX + X.FRAME, 0, true);
      d.setUint32(CTX + X.INST, 0, true);
      this.go();
    }
    return this.get(at.stack, this.type(i)[1]);
  }
  host(i, a) {
    const [ps, rs] = this.type(i);
    const args = ps.map((t, k) =>
      t === F64
        ? this.d.getFloat64(a + 8 * k, true)
        : wide(t)
          ? this.d.getBigInt64(a + 8 * k, true)
          : this.d.getInt32(a + 8 * k, true),
    );
    const r = this.hosts[i](...args);
    if (rs[0] === F64) this.d.setFloat64(a, r, true);
    else if (rs.length) this.big(a, r ?? 0);
  }
  go() {
    const { at } = this;
    for (;;) {
      const x = (o) => this.d.getUint32(CTX + o, true);
      const rec = at.code + (x(X.PLACE) & 0x7fffffff);
      const f = this.table.get(this.d.getUint32(rec, true));
      const why = f(
        CTX,
        at.stack + 8 * x(X.FRAME),
        INSTS + 128 * x(X.INST),
        this.d.getUint32(rec + 4, true),
        0,
      );
      this.left = (this.left ?? 0) + 1;
      switch (why & 255) {
        case RETURN:
          if (x(X.PLACE) !== 0) throw new Error(`returned to ${x(X.PLACE)}`);
          return;
        case HOST:
          this.host(x(X.A0), at.stack + 8 * x(X.A1));
          break;
        case TICK:
          this.count();
          break;
        case STACK:
          throw new Trap("call stack exhausted");
        case MEMORY: {
          const n = x(X.A1);
          const i = x(X.A0);
          const was = this.mems[i].pages;
          let ok = was + n <= this.mems[i].max;
          if (ok && n && !i) {
            try {
              this.memory.grow(n);
              this.see();
            } catch {
              ok = false;
            }
          }
          if (ok) this.sized(i, was + n);
          this.big(
            at.stack + 8 * (x(X.FRAME) + x(X.A2)),
            ok ? was : 0xffffffff,
          );
          break;
        }
        case TRAP:
          throw new Trap(TRAPS[why >> 8]);
        case HELP: {
          const op = x(X.A0) & 0xffff;
          const next = x(X.A2);
          this.help();
          // a throw has gone elsewhere
          if (op !== THROW && op !== THROWREF)
            this.d.setUint32(CTX + X.PLACE, next, true);
          break;
        }
        default:
          throw new Error(`left with ${why}`);
      }
    }
  }
}

// ---- the calls wa makes

function wasi(args, mem) {
  const files = [0, 1, 2, null];
  const list = args.map((a) => Buffer.from(a + "\0"));
  const iov = (p, n, f) => {
    let all = 0;
    for (let i = 0; i < n; i++, p += 8) {
      const [u8, d, base] = mem();
      const [a, len] = [
        d.getUint32(base + p, true),
        d.getUint32(base + p + 4, true),
      ];
      const k = len ? f(u8.subarray(base + a, base + a + len)) : 0;
      all += k;
      if (k < len) break;
    }
    return all;
  };
  const put = (p, v) => {
    const [, d, base] = mem();
    d.setUint32(base + p, v, true);
  };
  const calls = {
    args_sizes_get: (n, size) => (
      put(n, list.length),
      put(
        size,
        list.reduce((s, a) => s + a.length, 0),
      ),
      0
    ),
    args_get(p, b) {
      const [u8, , base] = mem();
      for (const a of list) {
        put(p, b);
        u8.set(a, base + b);
        p += 4;
        b += a.length;
      }
      return 0;
    },
    fd_prestat_get: (fd, p) => (fd === 3 ? (put(p, 0), put(p + 4, 1), 0) : 8),
    path_open(dir, how, p, n, flags, rights, inherit, fdflags, res) {
      const [u8, , base] = mem();
      const name = Buffer.from(u8.slice(base + p, base + p + n)).toString();
      try {
        put(res, files.push(fs.openSync(name, flags & 1 ? "w" : "r")) - 1);
        return 0;
      } catch {
        return 44;
      }
    },
    fd_close: (fd) => (files[fd] > 2 && fs.closeSync(files[fd]), 0),
    fd_read: (fd, p, n, res) => (
      put(
        res,
        iov(p, n, (b) => fs.readSync(files[fd], b)),
      ),
      0
    ),
    fd_write: (fd, p, n, res) => (
      put(
        res,
        iov(p, n, (b) => fs.writeSync(files[fd], b)),
      ),
      0
    ),
    environ_sizes_get: (n, size) => (put(n, 0), put(size, 0), 0),
    environ_get: () => 0,
    clock_time_get(id, precision, p) {
      const [, d, base] = mem();
      d.setBigInt64(base + p, process.hrtime.bigint(), true);
      return 0;
    },
    export_func: () => null,
    fmod: (a, b) => a % b,
    proc_exit(n) {
      throw new Exit(n);
    },
  };
  return (mod, name, kind) =>
    kind === 0 || kind === "function"
      ? (calls[name] ?? (mod === "math" ? Math[name] : () => 52))
      : undefined;
}
const exits = (f) => {
  try {
    f();
  } catch (e) {
    if (e instanceof Exit) process.exitCode = +e.message;
    else if (e instanceof Trap || e instanceof Thrown) {
      console.error(`trap: ${e.message}`);
      process.exitCode = 1;
    } else throw e;
  }
};
const said = (o) =>
  process.env.TIMES &&
  console.error(
    Object.entries(o)
      .map(([k, v]) => `${k} ${Number.isInteger(v) ? v : v.toFixed(1) + " ms"}`)
      .join(", "),
  );
function run([file, ...args]) {
  const b = fs.readFileSync(file);
  let p;
  const host = wasi([path.basename(file), ...args], () => [p.u8, p.d, p.mem]);
  p = new Program(b, host);
  const t = performance.now();
  exits(() => p.call(p.exports.get("_start")[1], []));
  said({
    "our compile": p.compiled,
    "V8 compile": p.linked,
    run: performance.now() - t,
    "times left": p.left,
    "bytes in": b.length,
    "bytes out": p.c.pieces.reduce((n, code) => n + code.length, 0),
  });
}
function v8([file, ...args]) {
  let x;
  const host = wasi([path.basename(file), ...args], () => [
    new Uint8Array(x.memory.buffer),
    new DataView(x.memory.buffer),
    0,
  ]);
  const t0 = performance.now();
  const m = new WebAssembly.Module(fs.readFileSync(file));
  const imports = {};
  for (const i of WebAssembly.Module.imports(m))
    (imports[i.module] ??= {})[i.name] = host(i.module, i.name, i.kind);
  x = new WebAssembly.Instance(m, imports).exports;
  const t = performance.now();
  exits(() => x._start());
  said({ "V8 compile": t - t0, run: performance.now() - t });
}

// ---- the spec's tests

// an extern is an object of a type of its own, with its number
const arg = (p, v) =>
  /^(extern|any)ref$/.test(v.type) && v.value !== "null"
    ? BigInt(p.alloc(1, 8, +v.value))
    : bits(v);
// how many bits a type or lane has
const BITS = { i8: 8, i16: 16, i32: 32, f32: 32, i64: 64, f64: 64 };
const bits = (v) =>
  v.type === "v128"
    ? v.value.reduce(
        (a, x, i) =>
          a |
          (BigInt.asUintN(BITS[v.lane_type], BigInt(x)) <<
            BigInt(i * BITS[v.lane_type])),
        0n,
      )
    : v.value === "null" || v.value === undefined
      ? 0n
      : /ref$/.test(v.type)
        ? BigInt(v.value) * 2n + 1n
        : BigInt(v.value);
function fits(want, have, p) {
  if (want.type === "either") return want.values.some((w) => fits(w, have, p));
  if (want.type === "v128") {
    const n = BITS[want.lane_type];
    return want.value.every((value, i) =>
      fits(
        { type: want.lane_type, value },
        BigInt.asUintN(n, have >> BigInt(i * n)),
        p,
      ),
    );
  }
  const n = BITS[want.type] ?? 64;
  have = BigInt.asUintN(/ref/.test(want.type) ? 32 : n, have);
  if (
    /^(extern|any)ref$/.test(want.type) &&
    want.value !== "null" &&
    want.value !== undefined
  )
    return (
      have !== 0n &&
      p.d.getUint32(p.obj(Number(have)) + 4, true) === +want.value
    );
  if (/^nan/.test(want.value)) {
    const quiet = n === 32 ? 0x7fc00000n : 0x7ff8000000000000n;
    return want.value === "nan:canonical"
      ? BigInt.asUintN(n - 1, have) === quiet
      : (have & quiet) === quiet;
  }
  if (
    /ref/.test(want.type) &&
    want.value !== "null" &&
    (want.type === "funcref" || want.value === undefined)
  ) {
    if (/^null|^refnull/.test(want.type)) return have === 0n;
    return want.type === "i31ref" ? (have & 1n) === 1n : have !== 0n;
  }
  return have === BigInt.asUintN(n, bits(want));
}
function spec(files) {
  const spectest = {
    global_i32: 666n,
    global_i64: 666n,
    global_f32: 0x4426a666n,
    global_f64: 0x4084d4cccccccccdn,
  };
  const host = (mod, name, kind) =>
    mod !== "spectest"
      ? undefined
      : kind === 0
        ? () => {}
        : kind === 3
          ? spectest[name]
          : undefined;
  const all = { ok: 0, bad: 0, modules: 0, undone: 0, "not tried": 0 };
  const why = {};
  for (const file of files) {
    const named = new Map();
    let cur = null;
    let shown = 0;
    const bad = (c, s) => {
      all.bad++;
      if (shown++ < 5)
        console.log(`${path.basename(file, ".json")}:${c.line}: ${s}`);
    };
    for (const c of JSON.parse(fs.readFileSync(file, "utf8")).commands) {
      if (c.type === "module" && c.module_type !== "text") {
        cur = null;
        try {
          cur = new Program(
            fs.readFileSync(path.join(path.dirname(file), c.filename)),
            host,
          );
          all.modules++;
        } catch (e) {
          if (e instanceof Undone) {
            all.undone++;
            why[e.message] = (why[e.message] ?? 0) + 1;
          } else bad(c, `module: ${e.message}`);
        }
        if (c.name) named.set(c.name, cur);
        continue;
      }
      // others can write to it from here on
      if (c.type === "register") {
        const p = c.name ? named.get(c.name) : cur;
        for (const [n, q] of named) if (q === p) named.delete(n);
        if (p === cur) cur = null;
      }
      const { action } = c;
      if (!action) continue;
      const p = action.module ? named.get(action.module) : cur;
      const e = p?.exports.get(action.field);
      if (!e) {
        all["not tried"]++;
        continue;
      }
      let have;
      try {
        have =
          action.type === "get"
            ? p.global(e[1])
            : p.call(
                e[1],
                action.args.map((v) => arg(p, v)),
              );
      } catch (e) {
        have = e;
      }
      // it can say which kind of ref is null
      if (c.text)
        c.text = c.text.replace(/^null \w+ reference$/, (s) =>
          s === TRAPS[11] ? s : TRAPS[10],
        );
      if (c.type === "assert_exception") {
        if (have instanceof Thrown) all.ok++;
        else bad(c, `wants an exception, not ${have}`);
      } else if (/trap|exhaustion/.test(c.type)) {
        if (
          have instanceof Trap &&
          (have.message.startsWith(c.text) || c.text.startsWith(have.message))
        )
          all.ok++;
        else bad(c, `wants ${c.text}, not ${have}`);
      } else if (have instanceof Error)
        bad(
          c,
          `${action.field}: ${have.stack.split("\n").slice(0, 2).join(" ")}`,
        );
      else if ((c.expected ?? []).every((w, i) => fits(w, have[i], p)))
        all.ok++;
      else
        bad(
          c,
          `${action.field}: wants ${JSON.stringify(c.expected)}, not ${have.map((v) => v.toString(16))}`,
        );
    }
  }
  console.log(
    Object.entries(all)
      .map(([k, v]) => `${v} ${k}`)
      .join(", "),
  );
  if (process.env.TIMES) console.log(why);
  process.exitCode = all.bad ? 1 : 0;
}

// what V8 & we get for each func: what it gives, or how it ends
function same(files) {
  let last;
  const all = { same: 0, trap: 0, thrown: 0, differ: 0, undone: 0 };
  for (const file of files) {
    const b = fs.readFileSync(file);
    let p;
    try {
      p = new Program(b, () => undefined);
    } catch (e) {
      if (!(e instanceof Undone)) throw new Error(`${file}: ${e.message}`);
      all.undone++;
      continue;
    }
    const plain = file.replace(/wasm$/, "plain");
    const x = new WebAssembly.Instance(
      new WebAssembly.Module(fs.existsSync(plain) ? fs.readFileSync(plain) : b),
    ).exports;
    const kind = x.h0 ? "h" : "f";
    for (const name of Object.keys(x).filter(
      (n) => n[0] === kind && n[1] <= "9",
    )) {
      const get = (f) => {
        try {
          return f();
        } catch (e) {
          if (
            e instanceof Trap ||
            e instanceof WebAssembly.RuntimeError ||
            e instanceof RangeError
          )
            return ((last = e.message), "trap");
          if (e instanceof Thrown || e instanceof WebAssembly.Exception)
            return "thrown";
          throw e;
        }
      };
      const [want, have] = [
        get(() => BigInt.asUintN(64, x[name]())),
        get(() => p.call(p.exports.get(name)[1], [])[0]),
      ];
      if (want !== have) {
        all.differ++;
        console.log(
          `${path.basename(file)} ${name}: V8 ${want}, we ${have} (${last})`,
        );
      } else all[typeof want === "string" ? want : "same"]++;
    }
  }
  console.log(
    Object.entries(all)
      .map(([k, v]) => `${v} ${k}`)
      .join(", "),
  );
  process.exitCode = all.differ ? 1 : 0;
}

if (what === "run") run(rest);
else if (what === "v8") v8(rest);
else if (what === "spec") spec(rest);
else if (what === "same") same(rest);
else if (what === "out")
  process.stdout.write(compile(fs.readFileSync(rest[0])).pieces[0]);
else {
  console.error("usage: wasm.js run|v8|spec|same|out JIT.wasm FILE ..");
  process.exitCode = 2;
}
