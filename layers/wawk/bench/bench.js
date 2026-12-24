#!/usr/bin/env node
// Times awk programs in wawk & in a reference awk (gawk unless --ref says otherwise).
// Build first: CPU=linux ./run.sh -n -l posix
// The programs are bench/*.awk, & from out/awk (bench/setup.js):
// goawk/tt.* run on goawk/foo.td, countwords/simple & countwords/optimized run on the King James bible.
// Each run is a fresh process, the best of -n runs is shown (default 3).
// Outputs are compared with the reference's, with lines sorted since `for (k in a)` has no set order,
// & a mismatch is marked with !, a failed run with ✗.
//   bench/bench.js                 every bench
//   bench/bench.js loop goawk      only these, a name or what it starts with
//   bench/bench.js -n 5            best of 5
//   bench/bench.js -j 8            run 8 benches at once (default 1), rows still print in order
//   bench/bench.js --ref mawk      compare with mawk
//   bench/bench.js --awk busybox   also time another awk, can be given more than once
//   bench/bench.js --vs dir        also time wawk from another copy of waxos, built there
import { fileURLToPath } from "node:url";
import path from "node:path";
import fs from "node:fs";
import { run, pool, wawk } from "./pool.js";

const here = path.dirname(fileURLToPath(import.meta.url)),
  top = path.join(here, "../../..");
const priv = path.join(top, "out", "awk");

const argv = process.argv.slice(2);
let runs = 3,
  jobs = 1,
  ref = "gawk",
  vs = null;
const names = [],
  awks = [];
for (let i = 0; i < argv.length; i++) {
  if (argv[i] === "-n") runs = +argv[++i];
  else if (argv[i] === "-j") jobs = +argv[++i];
  else if (argv[i] === "--ref") ref = argv[++i];
  else if (argv[i] === "--awk") awks.push(argv[++i]);
  else if (argv[i] === "--vs") vs = path.resolve(argv[++i]);
  else names.push(argv[i]);
}

// each bench is [name, cwd, args after the awk]
const benches = fs
  .readdirSync(here)
  .filter((f) => f.endsWith(".awk"))
  .sort()
  .map((f) => [f.slice(0, -4), here, ["-f", f]]);
const goawk = path.join(priv, "goawk");
if (fs.existsSync(goawk)) {
  for (const f of fs
    .readdirSync(goawk)
    .filter((f) => f.startsWith("tt."))
    .sort())
    benches.push([`goawk/${f}`, goawk, ["-f", f, "foo.td"]]);
}
const cw = path.join(priv, "countwords");
if (fs.existsSync(cw)) {
  for (const f of ["simple", "optimized"])
    benches.push([`countwords/${f}`, cw, ["-f", `${f}.awk`, "kjvbible.txt"]]);
}
if (!fs.existsSync(priv))
  console.error("no out/awk, bench/setup.js fetches more benches");

// each engine is [name, cmd, args before the bench's]
const engines = [
  ["wawk", ...wawk(top)],
  [ref, ref, []],
];
for (const a of awks) engines.push([a, a, []]);
if (vs) engines.push(["vs", ...wawk(vs)]);

const sorted = (s) => s.split("\n").sort().join("\n");
const fmt = (t) => (t >= 10 ? t.toFixed(1) : t.toFixed(2));

const todo = benches.filter(
  ([name]) =>
    !names.length || names.some((n) => name === n || name.startsWith(n)),
);
console.log(
  `| bench | ${engines.map((e) => e[0]).join(" | ")} | wawk/${ref} |`,
);
console.log(`|---|${engines.map(() => "---|").join("")}---|`);
// One bench's row: each engine's best time, marked if it failed or its output isn't the reference's
async function row([name, cwd, args]) {
  const res = [];
  for (const [, cmd, pre] of engines) {
    let best = Infinity,
      last;
    for (let i = 0; i < runs; i++) {
      last = await run(cmd, [...pre, ...args], { cwd });
      if (!last.ok) break;
      best = Math.min(best, last.t);
    }
    res.push({ t: best, ok: last.ok, out: sorted(last.out) });
  }
  const want = res[1].out;
  const cells = res.map((r, i) =>
    !r.ok ? "✗" : fmt(r.t) + (i !== 1 && r.out !== want ? " !" : ""),
  );
  const ratio = res[0].ok && res[1].ok ? (res[0].t / res[1].t).toFixed(2) : "";
  return `| ${name} | ${cells.join(" | ")} | ${ratio} |`;
}
await pool(todo, jobs, row, (line) => console.log(line));
