#!/usr/bin/env node
// Makes the wasm spec's tests into what spec-test.wa runs in waxos, & looks at what it says. See test.sh
//   spec.js make OUT FILE ..   a FILE is what wasm-tools json-from-wast writes, or a module of vectors.awk, gc.awk or arrays.awk.
//                              What those funcs have to give is what they do in V8. OUT gets scripts, their modules & a list of runs
//   spec.js check OUT SAID ..   SAID is what a part of the runs said
// Each assertion that a call gives something becomes a func "t:N" of its module, which calls & compares, & gives 1 if it's right.
// A trap ends the program, so each that should be one has a run of its own, which does all calls before it again.
// A script has a line for each thing to do, see spec-test.wa
import fs from "node:fs";
import path from "node:path";
import { words } from "../../js/proc.js";

const [what, out, ...rest] = process.argv.slice(2);

// ---- wasm

const uleb = (n) => {
  const b = [];
  do {
    b.push((n & 127) | (n > 127 ? 128 : 0));
    n = Math.floor(n / 128);
  } while (n);
  return b;
};
const sleb = (v) => {
  const b = [];
  for (;;) {
    const c = Number(v & 127n);
    v >>= 7n;
    if ((v === 0n && !(c & 64)) || (v === -1n && c & 64)) return [...b, c];
    b.push(c | 128);
  }
};
const text = (s) => {
  const b = [...Buffer.from(s)];
  return [...uleb(b.length), ...b];
};

class Wasm {
  constructor(b) {
    this.parts = [];
    for (let at = 8; at < b.length; ) {
      const id = b[at++];
      let n;
      [n, at] = this.num(b, at);
      this.parts.push({ id, b: b.subarray(at, at + n) });
      at += n;
    }
    this.head = b.subarray(0, 8);
    this.imports = [];
    let nf = 0;
    this.list(2, (b, at) => {
      let mod, name;
      [mod, at] = this.name(b, at);
      [name, at] = this.name(b, at);
      const kind = b[at++];
      if (kind === 0) nf++;
      this.imports.push({ mod, name, kind });
      if (kind === 0 || kind === 4)
        return this.num(b, kind === 4 ? at + 1 : at)[1];
      if (kind === 1) at = this.type(b, at);
      if (kind === 3) return this.type(b, at) + 1;
      const flags = b[at++];
      at = this.num(b, at)[1];
      return flags & 1 ? this.num(b, at)[1] : at;
    });
    this.nfuncs = nf + this.count(3);
    // whether each memory of its own has 64 bit addresses
    this.far = [];
    this.list(5, (b, at) => {
      const flags = b[at++];
      this.far.push(!!(flags & 4));
      at = this.num(b, at)[1];
      return flags & 1 ? this.num(b, at)[1] : at;
    });
    this.exports = new Map();
    this.list(7, (b, at) => {
      let name, i;
      [name, at] = this.name(b, at);
      const kind = b[at++];
      [i, at] = this.num(b, at);
      this.exports.set(name, { kind, i });
      return at;
    });
    // each type of a group has its own number
    this.ntypes = 0;
    const field = (b, at) =>
      b[at] === 0x78 || b[at] === 0x77 ? at + 2 : this.type(b, at) + 1;
    const one = (b, at) => {
      this.ntypes++;
      if (b[at] === 0x50 || b[at] === 0x4f) {
        let n;
        [n, at] = this.num(b, at + 1);
        while (n--) at = this.num(b, at)[1];
      }
      const kind = b[at++];
      if (kind === 0x5e) return field(b, at);
      let n;
      for (let k = kind === 0x60 ? 2 : 1; k; k--) {
        [n, at] = this.num(b, at);
        while (n--) at = kind === 0x60 ? this.type(b, at) : field(b, at);
      }
      return at;
    };
    this.list(1, (b, at) => {
      if (b[at] !== 0x4e) return one(b, at);
      let n;
      [n, at] = this.num(b, at + 1);
      while (n--) at = one(b, at);
      return at;
    });
    this.added = [];
  }
  num(b, at) {
    let v = 0;
    for (let s = 1; ; s *= 128) {
      const c = b[at++];
      v += (c & 127) * s;
      if (c < 128) return [v, at];
    }
  }
  name(b, at) {
    let n;
    [n, at] = this.num(b, at);
    return [Buffer.from(b.subarray(at, at + n)).toString(), at + n];
  }
  type(b, at) {
    return b[at] === 0x63 || b[at] === 0x64 ? this.num(b, at + 1)[1] : at + 1;
  }
  part(id) {
    return this.parts.find((p) => p.id === id);
  }
  count(id) {
    const p = this.part(id);
    return p ? this.num(p.b, 0)[0] : 0;
  }
  list(id, f) {
    const p = this.part(id);
    if (!p) return;
    let [n, at] = this.num(p.b, 0);
    while (n--) at = f(p.b, at);
  }
  // adds items to a list, making the section if there's none
  more(id, items) {
    const n = this.count(id);
    const old = this.part(id);
    const b = Buffer.from([
      ...uleb(n + items.length),
      ...(old ? old.b.subarray(this.num(old.b, 0)[1]) : []),
      ...items.flat(),
    ]);
    if (old) old.b = b;
    else {
      const order = [1, 2, 3, 4, 5, 13, 6, 7, 8, 9, 12, 10, 11];
      let i = this.parts.findIndex(
        (p) => p.id && order.indexOf(p.id) > order.indexOf(id),
      );
      if (i < 0) i = this.parts.length;
      this.parts.splice(i, 0, { id, b });
    }
  }
  // a func that takes nothing & gives an i64
  add(name, code) {
    this.added.push({ name, code });
  }
  bytes() {
    const a = this.added;
    if (a.length) {
      this.more(1, [[0x60, 0, 1, 0x7e]]);
      this.more(
        3,
        a.map(() => uleb(this.ntypes)),
      );
      this.more(
        7,
        a.map((f, i) => [...text(f.name), 0, ...uleb(this.nfuncs + i)]),
      );
      this.more(
        10,
        a.map((f) => [...uleb(f.code.length), ...f.code]),
      );
    }
    return Buffer.concat([
      this.head,
      ...this.parts.flatMap((p) => [
        Buffer.from([p.id, ...uleb(p.b.length)]),
        p.b,
      ]),
    ]);
  }
  // has all it imports from mod come from to
  rename(names) {
    const p = this.part(2);
    let [n, at] = this.num(p.b, 0);
    const items = [];
    const starts = [];
    this.list(2, (b, at0) => (starts.push(at0), this.skipimport(b, at0)));
    starts.push(p.b.length);
    for (let i = 0; i < n; i++) {
      const [mod, after] = this.name(p.b, starts[i]);
      items.push([...text(names(mod)), ...p.b.subarray(after, starts[i + 1])]);
    }
    p.b = Buffer.from([...uleb(n), ...items.flat()]);
  }
  skipimport(b, at) {
    at = this.name(b, at)[1];
    at = this.name(b, at)[1];
    const kind = b[at++];
    if (kind === 0 || kind === 4)
      return this.num(b, kind === 4 ? at + 1 : at)[1];
    if (kind === 1) at = this.type(b, at);
    if (kind === 3) return this.type(b, at) + 1;
    const flags = b[at++];
    at = this.num(b, at)[1];
    return flags & 1 ? this.num(b, at)[1] : at;
  }
}

// ---- values

const WIDTH = { i8: 8, i16: 16, i32: 32, f32: 32, i64: 64, f64: 64 };
const fixed = (v, bits) => {
  const b = Buffer.alloc(8);
  b.writeBigUInt64LE(BigInt.asUintN(bits, BigInt(v)));
  return [...b.subarray(0, bits / 8)];
};
const HEAPS = {
  funcref: 0x70,
  externref: 0x6f,
  anyref: 0x6e,
  eqref: 0x6d,
  i31ref: 0x6c,
  structref: 0x6b,
  arrayref: 0x6a,
  exnref: 0x69,
  nullref: 0x71,
  nullexternref: 0x72,
  nullfuncref: 0x73,
  nullexnref: 0x74,
};
const i32 = (v) => [0x41, ...sleb(BigInt.asIntN(32, BigInt(v)))];
const i64 = (v) => [0x42, ...sleb(BigInt.asIntN(64, BigInt(v)))];
const lanes = (v) => v.value.flatMap((x) => fixed(x, WIDTH[v.lane_type]));
// code that puts an arg on the stack. The host's refs are small numbers, which here are i31s
function arg(v) {
  switch (v.type) {
    case "i32":
      return i32(v.value);
    case "i64":
      return i64(v.value);
    case "f32":
      return [0x43, ...fixed(v.value, 32)];
    case "f64":
      return [0x44, ...fixed(v.value, 64)];
    case "v128":
      return [0xfd, 12, ...lanes(v)];
  }
  if (v.value === "null") return [0xd0, HEAPS[v.type]];
  if (v.type === "externref") return [...i32(v.value), 0xfb, 28, 0xfb, 27];
  if (v.type === "anyref") return [...i32(v.value), 0xfb, 28];
  return null;
}
// whether bits, which are on the stack, are what's wanted, which can be a kind of NaN
function same(want, bits) {
  const eq = bits === 64 ? 0x51 : 0x46;
  const and = bits === 64 ? 0x83 : 0x71;
  const n = bits === 64 ? i64 : i32;
  const top = bits === 64 ? 0x7ff8000000000000n : 0x7fc00000n;
  if (want === "nan:canonical")
    return [...n((1n << BigInt(bits - 1)) - 1n), and, ...n(top), eq];
  if (want === "nan:arithmetic") return [...n(top), and, ...n(top), eq];
  return [...n(want), eq];
}
// takes a value from the stack & puts an i32 there. Local 1 is a v128
function check(v) {
  switch (v.type) {
    case "i32":
      return same(v.value, 32);
    case "i64":
      return same(v.value, 64);
    case "f32":
      return [0xbc, ...same(v.value, 32)];
    case "f64":
      return [0xbd, ...same(v.value, 64)];
    case "v128": {
      if (!v.value.some((x) => x.startsWith("nan")))
        return [0xfd, 12, ...lanes(v), 0xfd, 0x23, 0xfd, 0x63];
      const wide = v.lane_type === "f64";
      return [
        0x21,
        1,
        ...v.value.flatMap((x, i) => [
          0x20,
          1,
          0xfd,
          wide ? 0x1d : 0x1b,
          i,
          ...same(x, wide ? 64 : 32),
          ...(i ? [0x71] : []),
        ]),
      ];
    }
    case "either": {
      // only numbers & vectors come so
      const t = v.values[0].type;
      const local =
        t === "v128"
          ? 1
          : t === "i64"
            ? 2
            : t === "i32"
              ? 3
              : t === "f32"
                ? 4
                : 5;
      return [
        0x21,
        local,
        ...v.values.flatMap((x, i) => [
          0x20,
          local,
          ...check(x).map((c) => c),
          ...(i ? [0x72] : []),
        ]),
      ];
    }
  }
  if (v.value === "null" || v.type.startsWith("null") || v.type === "refnull")
    return [0xd1];
  if (v.value !== undefined && v.type === "externref")
    return [0xfb, 26, 0xfb, 22, 0x6c, 0xfb, 29, ...i32(v.value), 0x46];
  if (v.value !== undefined && v.type === "anyref")
    return [0xfb, 22, 0x6c, 0xfb, 29, ...i32(v.value), 0x46];
  return [0xd1, 0x45];
}

// These want a host's ref to be no i31, & arg makes one of those
const HOSTREFS = [
  "br_on_cast 81",
  "br_on_cast_fail 81",
  "ref_cast 73",
  "ref_test 127",
  "ref_test 136",
];

// ---- the tests

// a module of random funcs, all ()->i64, those of vectors.awk named h & the others f. After those that don't trap its memory has to be the same too
function made(file, runs, want) {
  const name = `${path.basename(path.dirname(file))}-${path.basename(file, ".wasm")}`;
  const b = fs.readFileSync(file);
  const m = new Wasm(b);
  // relaxed ops can do more than one thing, so V8 gets another way to say it
  const plain = file.replace(/wasm$/, "plain");
  const mod = new WebAssembly.Module(
    fs.existsSync(plain) ? fs.readFileSync(plain) : b,
  );
  const names = [...m.exports.keys()];
  const all = names.some((n) => /^h\d/.test(n))
    ? names.filter((n) => /^h\d/.test(n))
    : names.filter((n) => /^f\d/.test(n));
  const lines = [`i 0 ${name}.wasm 0`];
  const fine = [];
  let x = new WebAssembly.Instance(mod).exports;
  for (const f of all) {
    const line = lines.length + 1;
    const call = [0x10, ...uleb(m.exports.get(f).i)];
    let v;
    try {
      v = x[f]();
    } catch (e) {
      if (
        !(
          e instanceof WebAssembly.RuntimeError ||
          e instanceof WebAssembly.Exception
        )
      )
        throw e;
      // its run calls nothing before it
      x = new WebAssembly.Instance(mod).exports;
      let why = null;
      try {
        x[f]();
      } catch (e) {
        why = words(e);
      }
      if (why) {
        runs.push(`${name} ${line}`);
        want[`${name} ${line}`] = why;
        lines.push(`x ${f.slice(1)} 1`);
        m.add(`t:${line}`, [0, ...call, 0x0b]);
      }
      // what it did before it trapped has to be undone
      x = new WebAssembly.Instance(mod).exports;
      for (const g of fine) x[g]();
      continue;
    }
    fine.push(f);
    lines.push(`y ${f.slice(1)} 1`);
    m.add(`t:${line}`, [0, ...call, ...i64(v), 0x51, 0xad, 0x0b]);
  }
  // the memories are m, m1 & m2
  names.filter((n) => /^m\d?$/.test(n)).forEach((name) => {
    const d = new DataView(x[name].buffer);
    let h = 0n;
    for (let i = 0; i < d.byteLength; i += 8)
      h = BigInt.asUintN(64, h * 31n + d.getBigUint64(i, true));
    lines.push("y memory 1");
    // local 0 is where it is, 1 the sum
    m.add(`t:${lines.length}`, [
      2,
      1,
      0x7f,
      1,
      0x7e,
      0x03,
      0x40,
      0x20,
      1,
      0x42,
      31,
      0x7e,
      0x20,
      0,
      ...(m.far[+name.slice(1)] ? [0xad] : []),
      0x29,
      0x43,
      ...uleb(+name.slice(1)),
      0,
      0x7c,
      0x21,
      1,
      0x20,
      0,
      0x41,
      8,
      0x6a,
      0x22,
      0,
      ...i32(d.byteLength),
      0x49,
      0x0d,
      0,
      0x0b,
      0x20,
      1,
      ...i64(h),
      0x51,
      0xad,
      0x0b,
    ]);
  });
  fs.writeFileSync(path.join(out, "s", `${name}.wasm`), m.bytes());
  fs.writeFileSync(path.join(out, "s", name), lines.join("\n") + "\n");
  runs.push(`${name} 0`);
}
function make(files) {
  fs.mkdirSync(path.join(out, "s"), { recursive: true });
  const runs = [];
  const want = {};
  const counts = { skip: 0 };
  for (const file of files) {
    if (file.endsWith(".wasm")) {
      made(file, runs, want);
      continue;
    }
    const name = path.basename(file, ".json");
    const dir = path.dirname(file);
    const all = JSON.parse(fs.readFileSync(file, "utf8")).commands;
    // a new script starts where nothing later uses what came before
    const named = new Map();
    const last = all.map(() => 0);
    let now = -1;
    const uses = (from, at) => {
      if (from >= 0) for (let k = from + 1; k <= at; k++) last[k] = 1;
    };
    const loaded = all.map((c, i) => {
      const b =
        c.filename &&
        c.module_type !== "text" &&
        !/malformed|invalid/.test(c.type)
          ? new Wasm(fs.readFileSync(path.join(dir, c.filename)))
          : null;
      for (const m of b?.imports ?? []) uses(named.get("as " + m.mod) ?? -1, i);
      // instances of a module that was only defined aren't made, but what imports from them has to know that
      if (/^module(_instance)?$/.test(c.type)) {
        now = i;
        if (c.name ?? c.instance) named.set(c.name ?? c.instance, i);
      } else if (c.type === "register") {
        const from = c.name ? named.get(c.name) : now;
        uses(from, i);
        named.set("as " + c.as, from);
      } else if (c.action)
        uses(c.action.module ? named.get(c.action.module) : now, i);
      return b;
    });
    let script = null;
    let insts, regs, names, cur, mods, spectest;
    const flush = () => {
      if (!script) return;
      if (!script.lines.length) {
        runs.splice(runs.indexOf(`${script.name} 0`), 1);
        return void (script = null);
      }
      for (const m of mods)
        fs.writeFileSync(path.join(out, "s", m.file), m.b.bytes());
      fs.writeFileSync(
        path.join(out, "s", script.name),
        script.lines.join("\n") + "\n",
      );
      script = null;
    };
    all.forEach((c, i) => {
      if (!script || (c.type === "module" && !last[i])) {
        flush();
        script = { name: `${name}.${c.line}`, lines: [] };
        runs.push(`${script.name} 0`);
        [insts, regs, names, cur, mods, spectest] = [
          0,
          new Map(),
          new Map(),
          null,
          [],
          0,
        ];
      }
      const say = (...l) => {
        script.lines.push(l.join(" "));
        return script.lines.length;
      };
      const skip = () => void counts.skip++;
      // sets up what a module imports. More than one other module can't be linked
      const link = (b) => {
        const from = new Set(
          b.imports.map((m) => m.mod).filter((m) => regs.has(m)),
        );
        if (from.size > 1 || [...from].some((m) => !regs.get(m))) return -1;
        // the memory of spectest is in a module of its own, as ours has another
        const memory = b.imports.some(
          (m) => m.mod === "spectest" && m.kind === 2 && !regs.has(m.mod),
        );
        if (memory && from.size) return -1;
        if (memory && !spectest) {
          spectest = ++insts;
          say("i", 0, "spectest.wasm", 0);
        }
        if (b.imports.length)
          b.rename((m) =>
            regs.has(m)
              ? "rt"
              : m === "spectest"
                ? memory
                  ? "rt"
                  : "env"
                : m === "rt" || m === "env"
                  ? "x"
                  : "none",
          );
        return memory ? spectest : from.size ? regs.get([...from][0]).n : 0;
      };
      if (/malformed|invalid/.test(c.type)) {
        if (c.module_type === "text") return;
        fs.copyFileSync(
          path.join(dir, c.filename),
          path.join(out, "s", c.filename),
        );
        say("b", c.line, c.filename);
      } else if (c.type === "module") {
        const b = loaded[i];
        cur = null;
        const rt = b ? link(b) : -1;
        if (rt < 0) {
          names.set(c.name, null);
          return skip();
        }
        cur = { n: ++insts, b, file: c.filename };
        mods.push(cur);
        names.set(c.name, cur);
        say("i", c.line, c.filename, rt);
      } else if (c.type === "register")
        regs.set(c.as, c.name ? names.get(c.name) : cur);
      else if (loaded[i] && /unlinkable|uninstantiable/.test(c.type)) {
        const rt = link(loaded[i]);
        if (rt < 0) return skip();
        mods.push({ b: loaded[i], file: c.filename });
        say("e", c.line, c.filename, rt);
        if (/uninst/.test(c.type)) want[`${script.name} 0 ${c.line}`] = c.text;
        // a func of another type links, as it does from JS. It fails when it's called
        else if (
          c.text === "incompatible import type" &&
          loaded[i].imports.every((m) => m.kind === 0)
        )
          want[`${script.name} 0 ${c.line}`] = "links";
      } else if (c.action) {
        if (HOSTREFS.includes(`${name} ${c.line}`)) return skip();
        const m = c.action.module ? names.get(c.action.module) : cur;
        const e = m?.b.exports.get(c.action.field);
        if (!e) return skip();
        const code = [6, 1, 0x7f, 1, 0x7b, 1, 0x7e, 1, 0x7f, 1, 0x7d, 1, 0x7c];
        if (c.action.type === "get") code.push(0x23, ...uleb(e.i));
        else {
          const args = c.action.args.map(arg);
          if (args.includes(null)) return skip();
          code.push(...args.flat(), 0x10, ...uleb(e.i));
        }
        const line = script.lines.length + 1;
        if (c.type === "assert_return") {
          for (const v of c.expected.toReversed())
            code.push(...check(v), 0x45, 0x20, 0, 0x72, 0x21, 0);
          code.push(0x20, 0, 0x45, 0xad, 0x0b);
        } else {
          // what it gives stays under this
          code.push(0x42, 1, 0x0f, 0x0b);
        }
        m.b.add(`t:${line}`, code);
        if (c.type === "assert_return" || c.type === "action")
          say("c", c.line, m.n);
        else {
          say("x", c.line, m.n);
          runs.push(`${script.name} ${line}`);
          want[`${script.name} ${line}`] =
            c.type === "assert_exception" ? "uncaught exception" : c.text;
        }
      } else skip();
    });
    flush();
  }
  fs.writeFileSync(path.join(out, "runs"), runs.join("\n") + "\n");
  fs.writeFileSync(
    path.join(out, "want.json"),
    JSON.stringify({ runs, want, counts }),
  );
  console.log(`${runs.length} runs`);
}

// whether what was said is the trap the spec wants. It has names for the kinds of null, & numbers
const agrees = (want, said) =>
  /^null .*reference/.test(want)
    ? /null .*reference/.test(said)
    : said.includes(want.replace(/ \d+$/, ""));

function checked(files) {
  const { runs, want, counts } = JSON.parse(
    fs.readFileSync(path.join(out, "want.json"), "utf8"),
  );
  const said = new Map(runs.map((r) => [r, []]));
  for (const file of files) {
    let to = [];
    for (const l of fs.readFileSync(file, "utf8").split("\n").filter(Boolean)) {
      if (!l.startsWith("= ")) to.push(l);
      else to = said.get(l.slice(2)) ?? [];
    }
  }
  let good = 0;
  let bad = 0;
  let undone = 0;
  let lax = 0;
  const fail = (...s) => {
    if (bad++ < 40) console.log(...s);
  };
  for (const [r, lines] of said) {
    if (!r.endsWith(" 0")) {
      if (lines.length === 1 && agrees(want[r], lines[0])) good++;
      else if (lines.length === 1 && lines[0] === "not done yet") undone++;
      else fail(`${r}: want ${want[r]}, got ${lines.join(" | ") || "nothing"}`);
      continue;
    }
    let done = false;
    for (const l of lines) {
      const [w, a, ...t] = l.split(" ");
      if (w === "ok") [good, done] = [good + +a, true];
      else if (w === "links" && want[`${r} ${a}`] === "links") lax++;
      else if (w === "undone") undone += +a;
      else if (w === "refused") {
        const e = want[`${r} ${a}`];
        if (e && e !== "links" && !agrees(e, t.join(" ")))
          fail(`${r}: line ${a}: want ${e}, got ${t.join(" ")}`);
        else good++;
      } else fail(`${r}: ${l}`);
    }
    if (!done) fail(`${r}: it didn't get to its end`);
  }
  console.log(
    `${good} passed, ${bad} failed, ${undone} not done yet, ${counts.skip} can't be run here, ${lax} link here`,
  );
  process.exitCode = bad ? 1 : 0;
}

if (what === "make") make(rest);
else if (what === "check") checked(rest);
else {
  console.error("usage: spec.js make OUT FILE.json .. | check OUT SAID");
  process.exitCode = 2;
}
