#!/usr/bin/env node
// Runs the compiler in node:
//   compile.js damage JIT.wasm BYTES FILE.wasm ..   damages modules at random, as many copies of each as make about BYTES, & sees that it
//      refuses the same ones as V8. V8 takes some that wasm 3.0 does not have, so where they differ wasm-tools has the last word
//   compile.js code JIT.wasm FILE.wasm ..   says a hash of the code each gives, as code.wa does. Leaves out those that are bad or not done yet
import fs from "node:fs";
import { spawnSync } from "node:child_process";
import path from "node:path";

const [what, jit, ...rest] = process.argv.slice(2);
const code = new WebAssembly.Module(fs.readFileSync(jit));
let x;
const start = () => void (x = new WebAssembly.Instance(code).exports);
start();

// null when it's compiled, 0 when that isn't done yet, or why not. use gets the memory & the address of OUT
function refuses(b, use) {
  try {
    const at = x.room(b.length);
    // most have a memory only for the module
    new Uint8Array((x.text ?? x.memory).buffer).set(b, at);
    const out = x.compile(at, b.length, 0);
    use?.(new DataView(x.memory.buffer), out);
    return null;
  } catch (e) {
    if (!(e instanceof WebAssembly.RuntimeError)) throw e;
    const [bad, err, pos] = [x.bad.value, x.err.value, x.at.value];
    const m = new Uint8Array(x.memory.buffer);
    // each has a new one after, as this one stopped halfway
    const why = Buffer.from(m.subarray(err, m.indexOf(0, err))).toString();
    start();
    if (bad === 2) return 0;
    return bad === 1 ? `${why}, at ${pos}` : `BROKE: ${e.message}`;
  }
}

function code_of(files) {
  for (const f of files) {
    const why = refuses(fs.readFileSync(f), (m, out) => {
      // OUT starts with how much code there is, & where
      const [n, at] = [m.getUint32(out, true), m.getUint32(out + 4, true)];
      let h = 0;
      for (let i = 0; i < n; i++)
        h = (Math.imul(h, 31) + m.getUint8(at + i)) | 0;
      console.log(path.basename(f), n, h >>> 0);
    });
    if (why?.startsWith?.("BROKE")) throw new Error(`${f}: ${why}`);
  }
}

let r = 0x9e3779b9;
const rand = (n) => {
  r ^= r << 13;
  r ^= r >>> 17;
  r ^= r << 5;
  return (r >>> 0) % n;
};
// what wasm 3.0 says
function fine_in_3(b) {
  const { status, error } = spawnSync(
    "wasm-tools",
    ["validate", "--features", "wasm3"],
    { input: b },
  );
  if (error) throw error;
  return status === 0;
}
function damage(bytes, files) {
  let [agree, fine, undone, lax, differ] = [0, 0, 0, 0, 0];
  for (const f of files) {
    const b = fs.readFileSync(f);
    if (b.length < 9) continue;
    const times = Math.min(20000, Math.floor(bytes / (b.length + 2000)));
    for (let i = 0; i < times; i++) {
      const c = new Uint8Array(b);
      for (let k = Math.min(i, 1 + (i % 3)); k; k--) {
        const at = 8 + rand(c.length - 8);
        c[at] = [rand(256), c[at] ^ (1 << rand(8)), c[8 + rand(c.length - 8)]][
          rand(3)
        ];
      }
      const why = refuses(c);
      if (why === 0) {
        undone++;
        continue;
      }
      const broke = why?.startsWith("BROKE");
      const ok = WebAssembly.validate(c);
      if (ok) fine++;
      if (ok === (why === null) && !broke) agree++;
      else if (!broke && fine_in_3(c) === (why === null)) lax++;
      else if (differ++ < 20)
        console.log(
          `${path.basename(f)} ${i}: we say ${why ?? "fine"}; V8 ${ok ? "takes it" : "refuses it"}`,
        );
    }
  }
  console.log(
    `${agree} agree, ${fine} of them fine, ${lax} only V8 sees another way, ${undone} not done yet, ${differ} differ`,
  );
  process.exitCode = differ ? 1 : 0;
}

if (what === "code") code_of(rest);
else if (what === "damage") damage(+rest[0], rest.slice(1));
else {
  console.error(
    "usage: compile.js damage JIT.wasm BYTES FILE.wasm .. | code JIT.wasm FILE.wasm ..",
  );
  process.exitCode = 2;
}
