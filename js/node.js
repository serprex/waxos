#!/usr/bin/env node
// Runs waxos's programs in node without k1, so that V8 compiles them. It's for boot/js/node.sh, which builds when k1 is broken, & for tests, which
// compare k1 with it. All else is on k1: CPU=wasm ./run.sh has it in node
//   node js/node.js ROOT.tar.gz [CMD ARGS..]    with no command, runs the layer's init
//   node js/node.js -r DIR ..           with this computer's own DIR in it, at its own path, where commands start. What they change
//                                        there changes for real. -r DIR:AT has it at AT, & there can be more than one, as in run.sh
// ROOT.tar.gz is a root, with os.wasm, from os/alone.wa, next to it
import fs from "node:fs";
import { spawnSync } from "node:child_process";
import { gunzipSync } from "node:zlib";
import { pathToFileURL } from "node:url";
import { Worker, isMainThread, parentPort } from "node:worker_threads";

if (isMainThread) {
  const { Kernel } = await import("./kernel.js");
  const { real } = await import("./real.js");
  const { net } = await import("./net.js");
  const argv = process.argv.slice(2);
  const reals = [];
  while (argv[0] === "-r" && argv.length > 1) reals.push(argv.splice(0, 2)[1]);
  const [file, ...args] = argv;
  if (!file) {
    console.error("usage: node.js [-r DIR[:AT]].. ROOT.tar.gz [CMD ARGS..]");
    process.exit(2);
  }
  let tar = fs.readFileSync(file);
  if (tar[0] === 0x1f) tar = gunzipSync(tar);
  const os = new WebAssembly.Module(
    fs.readFileSync(new URL("os.wasm", pathToFileURL(file))),
  );
  let reading = false;
  // the terminal's modes are set with stty, as node can't choose its characters. was is how it had them before
  const stty = (...a) =>
    spawnSync("stty", a, { stdio: ["inherit", "pipe", "ignore"] })
      .stdout?.toString()
      .trim();
  const key = (c) =>
    !c
      ? "undef"
      : c < 32 || c === 127
        ? "^" + String.fromCharCode(c ^ 64)
        : c < 127
          ? String.fromCharCode(c)
          : `0x${c.toString(16)}`;
  let was = null;
  let set = "";
  const outside = net(() => k.net());
  const k = new Kernel(
    {
      tty: process.stdin.isTTY && process.stdout.isTTY,
      real: real(),
      net: outside.call,
      worker(onmessage, onerror) {
        const w = new Worker(new URL(import.meta.url));
        w.on("message", onmessage);
        w.on("error", onerror);
        return { post: (m) => w.postMessage(m), kill: () => w.terminate() };
      },
      write(fd, b) {
        for (let at = 0; at < b.length; ) {
          try {
            at += fs.writeSync(fd, b, at);
          } catch (e) {
            if (e.code === "EPIPE") process.exit(1);
            if (e.code !== "EAGAIN") throw e;
          }
        }
      },
      want() {
        if (!reading) {
          reading = true;
          process.stdin.on("data", (b) => {
            process.stdin.pause();
            // enter, as terminals mostly have it
            k.typed(
              new Uint8Array(b).map((c) =>
                c === 13 && process.stdin.isTTY ? 10 : c,
              ),
            );
          });
          process.stdin.on("end", () => k.end());
        }
        process.stdin.resume();
      },

      // the kernel does what MIN & TIME are for
      modes: (
        [lines, echo, sigs],
        [eof, eol, erase, intr, kill, , quit, start, stop, susp],
      ) => {
        if (!process.stdin.isTTY) return;
        const chars = Object.entries({
          eof,
          eol,
          erase,
          intr,
          kill,
          quit,
          start,
          stop,
          susp,
        }).flatMap(([n, c]) => [n, key(c)]);
        const flags = Object.entries({
          icanon: lines,
          iexten: lines,
          ixon: lines,
          echo,
          isig: sigs,
        }).map(([n, on]) => (on ? n : "-" + n));
        if (set === (set = String([...flags, ...chars]))) return;
        if (was === null) {
          was = stty("-g");
          process.on("exit", () => stty(was));
        }
        stty(...flags, ...chars);
      },
      size: () =>
        process.stdout.isTTY
          ? [process.stdout.rows, process.stdout.columns]
          : [0, 0],
      exit: (status) => outside.flush().then(() => process.exit(status)),
    },
    os,
  );
  // ^\ still ends node
  if (process.stdin.isTTY) {
    process.on("SIGINT", () => k.interrupt(2));
    process.on("SIGTSTP", () => k.interrupt(20));
    process.stdout.on("resize", () => k.resized());
  }
  k.boot(new Uint8Array(tar));
  // args are strings with a char for each byte
  const latin = (a) => Buffer.from(a).toString("latin1");
  let cwd = "/";
  for (const r of reals) {
    const i = r.lastIndexOf(":/");
    const name = i < 0 ? r : r.slice(0, i);
    let dir;
    try {
      dir = fs.realpathSync(name, { encoding: "latin1" });
    } catch (e) {
      console.error(`node.js: ${e.message}`);
      process.exit(1);
    }
    if (i < 0) cwd = dir;
    const e = k.real(dir, i < 0 ? dir : latin(r.slice(i + 1)));
    if (e) {
      console.error(`node.js: real ${name}: error ${e}`);
      process.exit(1);
    }
  }
  k.start(args.map(latin), cwd);
} else {
  const { message } = await import("./proc.js");
  parentPort.on("message", (m) => message(m, (r) => parentPort.postMessage(r)));
}
