#!/usr/bin/env -S node --no-warnings
//   boot/seed/js/node.js TAPE       MEMORY=N has k1 use N MiB, 2048 at most, not 1024
import fs from "node:fs";
import { net } from "../../../js/net.js";
import { real } from "../../../js/real.js";
import { seed } from "./seed.js";

const [file] = process.argv.slice(2);
if (!file) {
  console.error("usage: node.js TAPE");
  process.exit(2);
}
const { stdin, stdout } = process;
// what was typed & not read yet. stdin is only read while there's none
const typed = [];
let ended = false;
let reading = false;
let wake = () => {};
const heard = () => wake();
const outside = net(heard);
const listen = () => {
  if (!reading) {
    reading = true;
    stdin.on("data", (b) => {
      stdin.pause();
      typed.push(b);
      heard();
    });
    stdin.on("end", () => {
      ended = true;
      heard();
    });
    stdout.on("resize", heard);
  }
  if (!ended && !typed.length) stdin.resume();
};
const host = {
  write(fd, b) {
    for (let at = 0; at < b.length; ) {
      try {
        at += fs.writeSync(fd, b, at);
      } catch (e) {
        // nobody can have it
        if (e.code !== "EAGAIN") return;
      }
    }
  },
  read(n) {
    if (!typed.length) {
      if (ended) return null;
      listen();
      return new Uint8Array(0);
    }
    const b = typed.shift();
    if (b.length > n) typed.unshift(b.subarray(n));
    return b.subarray(0, n);
  },
  wait: (ms) =>
    new Promise((go) => {
      if (ms <= 0 || outside.some()) return setImmediate(go);
      const t = setTimeout(() => wake(), ms);
      wake = () => {
        wake = () => {};
        clearTimeout(t);
        go();
      };
    }),
  tty() {
    if (!stdin.isTTY) return false;
    stdin.setRawMode(true);
    return true;
  },
  size: () => [stdout.rows ?? 0, stdout.columns ?? 0],
  quit: (status) => outside.flush().then(() => process.exit(status)),
  memory: process.env.MEMORY,
  real: real(),
  net: outside.call,
  file(u8, op, h, p, n) {
    try {
      if (op === 0)
        return fs.openSync(Buffer.from(u8.slice(p, u8.indexOf(0, p))), "w");
      if (op === 2) fs.closeSync(h);
      else
        for (let at = 0; at < n; )
          at += fs.writeSync(h, u8, p + at, n - at);
      return 0;
    } catch {
      return -1;
    }
  },
};
try {
  await seed(fs.readFileSync(file), host);
} catch (e) {
  console.error("seed:", e);
  process.exit(125);
}
