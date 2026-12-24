#!/usr/bin/env -S node --no-warnings
// Runs one program with node's own WASI, & none of waxos's: what the first steps from hex.wasm need, & tests of what only wants WASI
//   boot/js/host.js NAME [ARG ..]     NAME is a file in $WAXBIN, or a path if it has a /
import { WASI } from "node:wasi";
import fs from "node:fs";

const [name, ...args] = process.argv.slice(2);
if (!name) {
  console.error("usage: host.js NAME [ARG ..]");
  process.exit(2);
}
const fail = (status, e) => {
  fs.writeSync(2, `${name}: ${e}\n`);
  process.exit(status);
};
let bytes;
try {
  bytes = fs.readFileSync(
    name.includes("/") ? name : `${process.env.WAXBIN ?? "."}/${name}`,
  );
} catch {
  fail(127, "not found");
}
const wasi = new WASI({
  version: "preview1",
  args: [name, ...args],
  env: process.env,
  preopens: { ".": ".", "/": "/" },
  returnOnExit: true,
});
const imports = wasi.getImportObject();
// our programs give a whole path to any dir. The one for / is fd 4
const open = imports.wasi_snapshot_preview1.path_open;
let program;
imports.wasi_snapshot_preview1.path_open = (fd, how, p, n, ...rest) =>
  new Uint8Array(program.exports.memory.buffer)[p] === 47
    ? open(4, how, p + 1, n - 1, ...rest)
    : open(fd, how, p, n, ...rest);
try {
  program = new WebAssembly.Instance(new WebAssembly.Module(bytes), imports);
  process.exitCode = wasi.start(program);
} catch (e) {
  fail(134, e.message);
}
